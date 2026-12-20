{ Doom 3 gameplay on top of TDoom3Map: doors that open when you come near
  (idDoor), func_rotating, speakers playing sound shaders, md5 creatures
  that chase and claw the player (a tiny idAI), the player's pistol, health,
  flashlight and death.

  Entity activation (idEntity::ActivateTargets / Event_Activate): triggers
  touched by the player (trigger_once / trigger_multiple / trigger_hurt,
  their volumes from the .cm models) and trigger_relay / trigger_count fire
  the entities named by their "target", "target1"... keys: lights switch
  on / off, speakers start / stop, hidden entities show, doors unlock or
  open, hidden monsters appear and dormant ones wake up, func_remove removes
  its targets. Firings wait in a queue (their "delay"), processed in Update,
  so chains of relays can't recurse.

  Scripts (Doom3Script): script/doom_main.script and maps/<map>.script are
  compiled when the map spawns; the map script's main, worldspawn's "call"
  keys and triggers' "call" keys start script threads. Their events reach
  the game through TD3GameScriptHost: sys.trigger, lights on / off and
  colors, doors, hide / show, entity keys, bind / unbind, and idMover's
  moves and rotations (TD3ScriptMover) that sys.waitFor waits for.

  Cinematics: activating an idCameraAnim entity plays its .md5camera
  (Doom3Camera) as the view, then fires its targets; idCameraView shows the
  view from an entity; trigger_fade and sys.fadeIn / fadeOut / fadeTo fade
  the screen; info_player_teleport moves the player. TViewPlay applies
  them (CinematicActive, CinematicView, FadeColor, TakeTeleport).
  idAnimated models (ships, props of cinematics) play their "anim" when
  activated and then fire their targets (TD3Animated); cinematic
  characters ("cinematic" "1") play theirs once.

  Actors (TD3Actor): idAI entities whose script object is a "character"
  (Mars City's people) run their AI script like idAI: the object's init,
  then state functions (setState) in the main thread, and animation states
  (animState) in a thread per channel; the game moves and turns them
  (moveToEntity, turnTo), plays their animations and keeps their AI_*
  flags up to date. Monsters whose script object the game supports
  (ScriptedMonsterObjects: zombies) run theirs too, with the player as
  their enemy: checkForEnemy, moveToEnemy, testMeleeAttack and the melee
  frame commands of their animations; shots set AI_PAIN, death starts
  state_Killed. launch_missile frame commands and attackMissile fire
  projectiles (TD3Projectile: the monster's def_projectile, homing for
  idGuidedProjectile, bouncing without detonate_on_world) at the player;
  create_missile holds one in the hand until then.

  Everything here is in CGE coordinates (Y up); Doom 3 units are kept
  (1 unit = 1 inch), so speeds and sizes are Doom 3's numbers. }
unit Doom3World;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleVectors, CastleTransform, CastleScene, CastleSoundEngine, CastleBoxes, CastleBehaviors, CastleTimeUtils,
  CastleRenderOptions, X3DNodes, X3DFields,
  Doom3Level, Doom3MapFile, Doom3Decls, Doom3Script, Doom3Camera, Doom3Md5, Doom3Aas, Doom3Ragdoll,
  Doom3Particles, Doom3Decals, Doom3Gui, Doom3Pda, Doom3Portals, Doom3Materials, Doom3PlayerPhysics;

const
  { the timed parts of TD3Game.Update }
  UpdatePartCount = 15;
  UpdatePartName: array [0..UpdatePartCount - 1] of String = ('movers', 'bindings', 'moveables',
    'misc', 'projectiles', 'brass', 'particles', 'pvs', 'monsters', 'triggers', 'actors', 'focus',
    'weapon', 'scripts', 'views');

type
  { A monster's route through the AAS (the path between the areas it was
    computed for). }
  TD3Route = record
    FromArea, ToArea: Integer;
    Found: Boolean;
    { found with the flying travel flags }
    Fly: Boolean;
    { not found, but there is one through closed areas (a locked door): it
      can't get there now (AI_DEST_UNREACHABLE) }
    ClosedOff: Boolean;
    { the AAS file's Stamp it was made at }
    Stamp: Integer;
    Path: TD3AasPath;
  end;

  TD3PointArray = array of TVector3;

  { a polygon of the map's collision model that blocks the player }
  TD3ClipPoly = record
    Poly: Integer;
    Lo, Hi: TVector3;
    Stamp: Cardinal;
    { who it blocks }
    Player, Monsters: Boolean;
  end;

  TD3MessageEvent = procedure (const Msg: String) of object;
  TD3BoolEvent = procedure (const Value: Boolean) of object;

  { An objective the player was given (idObjective / idPlayer::GiveObjective). }
  TD3Objective = record
    Title, Text, Screenshot: String;
    Complete: Boolean;
  end;

  TD3MapEntityArray = array of TD3MapEntity;

  { A target_fadeentity fade of an entity's color (shader parms 0..3). }
  TD3EntityFade = record
    EntityName: String;
    From, To_: TVector4;
    Start, Duration: Single;
  end;

  { A target_setinfluence (idTarget_SetInfluence, the demonic influences):
    the lights and static entities it recolors, its pending events (-1:
    none). }
  TD3Influence = class
    Entity: TD3MapEntity;
    Lights, Statics: array of String;
    { speakers with snd_demonic, entities with gui_demonic }
    Speakers, Guis: array of String;
    { the lights' colors before the influence (restored after it) }
    LightColors: array of TVector3;
    Delay, ActivateAt, ClearFlashAt, FlashSeconds, RestoreAt, FovEndAt: Single;
    RestoreOnTrigger: Boolean;
  end;

  { A light a script spawned (sys.spawn of "light", or of an entityDef with
    spawnclass idLight: the guardian's and its seekers' lights): a CGE
    point light, placed, bound and moved like other entities
    (TD3Game.TransformOf). }
  TD3ScriptLight = class
    Entity: TD3MapEntity;
    Light: TCastlePointLight;
    { "_color" / setColor, and the hue of the shader's image }
    Color, Tint: TVector3;
    On: Boolean;
    { fadeInLight / fadeOutLight: Fade goes from FadeFrom to FadeTo }
    Fade, FadeFrom, FadeTo, FadeStart, FadeTime: Single;
    { a light volume (TDoom3Map.DynamicLightVolume): its radius, and the
      world place (CGE) its matrix was made for }
    Volume: Boolean;
    VolumeRadius: Single;
    VolumeAt: TVector3;
    destructor Destroy; override;
  end;

  TD3MoverKind = (mkDoor, mkRotating, mkBobbing, mkPendulum);
  TD3DoorState = (dsClosed, dsOpening, dsOpen, dsClosing);

  TD3Mover = class
    Brush: TD3BrushEntity;
    Kind: TD3MoverKind;
    State: TD3DoorState;
    { doors }
    ClosedPos, MoveDir: TVector3;
    Distance, Speed, Wait, Timer, Progress: Single;
    TriggerBox: TBox3D;
    Locked, NoTouch: Boolean;
    { "locked" 2: an activation only unlocks it, 1: it opens too }
    LockKind: Integer;
    { "toggle": it stays open until activated again; "continuous": it
      activates itself, "delay" after the start and "wait" after it shut
      (ActivateAt, the game time, -1: none); "start_open": it starts at
      the moved place, and its portal open }
    Toggle, Continuous, StartOpen: Boolean;
    ActivateAt: Single;
    { touched while locked: snd_locked at most every 10 s }
    NextLockedSound: Single;
    SoundOpen, SoundClose: TCastleSound;
    Sounds: TCastleSoundSource;
    { portals this door closes when it is shut }
    Portals: array of Integer;
    { "team": doors that open and close together (double doors) }
    Team: String;
    { rotating }
    RotAxis: TVector3;
    RotSpeed, Angle: Single;
    { func_rotating turning ("start_on", toggled by activation) }
    Running: Boolean;
    { func_bobbing / func_pendulum: idExtrapolate's DECELSINE | NOSTOP from
      the map's start, Phase seconds late; BasePos / BaseRotation are the
      spawn pose }
    Time, Phase, Duration: Single;
    BobDelta: TVector3;
    SwingSpeed: Single;
    BasePos: TVector3;
    BaseRotation: TVector4;
    { an elevator's inner door rides with it (idDoor bound to the
      elevator's team): offset by how far Master moved since MasterStart }
    Master: TCastleTransform;
    MasterStart: TVector3;
    TriggerBoxBase: TBox3D;
    { disabled by its elevator (idDoor::Enable): touching doesn't open it }
    Disabled: Boolean;
    { "requires": the player opens it only carrying the item of that
      inv_name ("removeItem": which it then takes, idGameLocal::RequirementMet) }
    Requires: String;
    RemoveItem: Boolean;
    { Update set it: the door got fully open this frame, the game fires its
      targets (idMover_Binary::Event_Reached_BinaryMover at position 2) }
    JustOpened: Boolean;
    { the same for shut ("triggerClosed", "continuous") }
    JustClosed: Boolean;
    { shut and locked (or "no_touch"): the monsters' routes don't lead
      through it (idDoor::SetAASAreaState), and where it was then }
    AreasClosed: Boolean;
    AreasLo, AreasHi: TVector3;
    procedure Update(const SecondsPassed: Single);
    procedure Open;
    procedure Close;
  end;

  TD3ElevatorState = (esInit, esIdle, esWaitingOnDoors, esMoving);

  { func_elevator (idElevator): goes to "floorPos_N" when its GUI says
    "changefloor N" or it is activated ("trigger", "triggerFloor"), closing
    its doors first ("innerdoor" rides with it, "floorDoor_N"), opening them
    on arrival ("pauseOnFloor" / "pauseTime"), back to "returnFloor" after
    "returnTime". It moves like a script mover (move_time, move_speed,
    accel_time, decel_time). }
  TD3Elevator = class
    Entity: TD3MapEntity;
    Floors: array of record
      Floor: Integer;
      Door: String;
      Pos: TVector3; { Doom 3 world origin }
    end;
    State: TD3ElevatorState;
    CurrentFloor, PendingFloor, LastFloor: Integer;
    ControlsDisabled: Boolean;
    { posted events (game time, -1: none): a retried gotoFloor, the
      arrival after pauseTime, the return }
    RetryAt, ArriveAt, ReturnAt, LastTouch: Single;
    RetryFloor: Integer;
    function FloorIndex(const Floor: Integer): Integer;
  end;

  TD3MonsterState = (msIdle, msChase, msAttack, msDead);

  TD3Actor = class;
  TD3Projectile = class;

  { A damage def (a damage_* entityDef, idGameLocal's damage decls). }
  TD3DamageInfo = record
    Found: Boolean;
    Damage: Integer;
    { knockback (20 when missing), gib (the victim is gibbed when killed),
      noGod (hurts in god mode), noArmor, burn (a burning death) }
    Knockback: Single;
    Gib, NoGod, NoArmor, Burn: Boolean;
  end;

  TD3Monster = class
    Model: TD3ModelEntity;
    { its script's ignoreDamage (idActor::Event_IgnoreDamage, fl.takedamage
      off) until allowDamage: nothing hurts it (the guardian, which dies
      with its spawner; turrets; Resurrection of Evil's hunter between
      its phases) }
    NoDamage: Boolean;
    { Resurrection of Evil's setDamageCap (idActor::damageCap): hits don't
      take its health under DamageCap (the hunters' and the Maledict's
      phases) }
    HasDamageCap: Boolean;
    DamageCap: Integer;
    { set when its AI script runs it (the simple AI is off) }
    Actor: TD3Actor;
    State: TD3MonsterState;
    Health: Integer;
    Yaw: Single;
    AttackTimer, StateTime, PainTime: Single;
    { gibbed when killed: its body shrivels from GibTime, then goes }
    Gibbed: Boolean;
    GibTime: Single;
    { no pain before (pain_delay), a pain anim is playing (the simple AI) }
    PainDebounce: Single;
    { idActor's damage groups by joint ("damage_zone <group>" joint lists,
      "damage_scale <group>"), built at the first hit; the pain anim of the
      last hit ("pain_<group>" when the model has it, else "pain") }
    JointZones: array of String;
    JointScales: array of Single;
    ZonesBuilt: Boolean;
    { idAI's ignore_obstacles (the spawn key, the script's avoidObstacles):
      no steering around other monsters and moveables }
    IgnoreObstacles: Boolean;
    IgnoreObstaclesRead: Boolean;
    { damage that got through (a damage cap may keep the health) }
    DamageTaken: Int64;
    PainAnimName: String;
    LastHitZone: String;
    PainAnim: Boolean;
    { its sound key last played (snd_pain_small, snd_death...), for tests }
    LastSound: String;
    Radius, Height: Single;
    { the part of it every shot hits (its mesh besides: RayMonster) }
    HitRadius, HitHeight: Single;
    { where it was at the last trigger touches, and whether it moved since:
      an AI touches triggers only when it moved (idAI::AnimMove) }
    TouchPos: TVector3;
    TouchPosSet, Moved: Boolean;
    { it walked against something and got nowhere: a door that shut in its
      face opens for that too }
    Pushed: Boolean;
    { "trigger" "1": doesn't wake up on sight, only when triggered (no
      triggers yet) or hurt }
    Dormant: Boolean;
    Route: TD3Route;
    { the obstacles it steered around, logged once each: |name|name| }
    AvoidLogged: String;
    { jammed (its steps over a second got it less than a quarter of their
      length away): it walks through obstacles until
      AvoidOffUntil (game time). The second's start (AvoidWindowStart; 0:
      none), its place then, the steps since. Over a second, not
      a frame: swinging behind one, or across an area's edge where the
      route's next point flips, it goes a unit nearer, then a unit back. }
    AvoidOffUntil, AvoidWindowStart, AvoidWindowSteps: Single;
    AvoidWindowPos: TVector3;
    { the moveable its last step pressed into (MOVE_STATUS_BLOCKED_BY_OBJECT,
      getObstacle; it kicks it), nil without one }
    BlockedBy: TObject;
    { a flying monster killed in the air falls (FallSpeed, units per
      second, CGE down) before it sinks }
    Falling: Boolean;
    FallSpeed: Single;
    { its corpse's ragdoll (its "ragdoll" key), nil without one }
    Ragdoll: TD3Ragdoll;
    { the monster review (TrackMonsters, MonsterReport): it was shown, it
      was after the player; how far it went (TrackPos: where it was last
      frame) and its farthest from its spawn point (on the floor plan);
      its feet's height over the floor below, checked once a second while
      it lives on its feet (FloorGapMin / Max over FloorChecks) }
    Appeared, Woke: Boolean;
    { removed by the map or a script (func_remove, sys.remove) }
    Removed: Boolean;
    TrackPos: TVector3;
    Travelled, Farthest, FloorCheckTime: Single;
    { seconds alive and after the player }
    AwakeSeconds: Single;
    FloorGapMin, FloorGapMax: Single;
    FloorChecks: Integer;
    destructor Destroy; override;
    function Position: TVector3;
    function Center: TVector3;
  end;

  { What a sound source that isn't a speaker sits on: heard through a
    portal, the anchor is put in that portal's direction at the path's
    distance (UpdateSoundAnchor). Under an entity's transform it rides
    with it; Fixed, it is a place in the map (Home). }
  TD3SoundAnchor = class(TCastleTransform)
  public
    Fixed: Boolean;
    Home: TVector3;
    HeardPortal: Integer;
    SoundName: String;
  end;

  TD3Speaker = class
    Entity: TD3MapEntity;
    Transform: TCastleTransform;
    Source: TCastleSoundSource;
    { replaced by its demonic sound (SetSpeakerDemonic): it doesn't exist }
    DemonicOff: Boolean;
    Sound: TCastleSound;
    { "s_global": heard everywhere, no position }
    Global: Boolean;
    Looping: Boolean;
    { a looping speaker is on (triggers toggle it); it plays only while it
      can be heard (UpdateSoundOcclusion), so far speakers don't take the
      sound sources }
    On: Boolean;
    { fadeSound on the speaker: its volume factor, going from FadeFrom to
      FadeTo over FadeTime seconds from FadeStart }
    FadeFrom, FadeTo, FadeStart, FadeTime: Single;
    Faded: Boolean;
    { where it is, and where UpdateSoundOcclusion last put its transform
      (heard through a portal, it plays from that portal's direction); the
      portal it is heard through, -1 for none }
    Home, Placed: TVector3;
    HeardPortal: Integer;
    function FadeFactor(const Time: Single): Single;
    destructor Destroy; override;
  end;

  { a sound's loudness (0..1 and over), 60 values a second }
  TD3Envelope = array of Single;

  { A light's s_shader sound, for its shader's "sound" (its amplitude):
    not played (a thousand buzzing lights would take the sound sources
    from the fight), only its time }
  TD3LightSound = record
    Light: Integer;
    { the light whose sound it is: Light itself, or the lamp that targets it
      (LinkLightSounds) }
    Source: Integer;
    { the sound's peak amplitude per 1/60 s (SoundEnvelope) }
    Envelope: TD3Envelope;
    { a looping shader with a lead-in: Envelope is the lead-in's then the
      loop's, and only the part from LoopStart repeats (idSoundEmitterLocal::
      CurrentAmplitude); 0 otherwise }
    LoopStart: Integer;
    Looping: Boolean;
    StartTime: Single;
  end;

  TD3SoundFade = record
    Key: String;
    From, ToVolume, Start, Time: Single;
  end;

  { tkTouch: idTrigger_Touch (on or off, each frame calls its function
    with every entity in it) }
  TD3TriggerKind = (tkOnce, tkMultiple, tkHurt, tkTouch);

  { A trigger volume touched by the player (idTrigger_Multiple,
    idTrigger_Hurt; trigger_once is a trigger_multiple firing once). }
  TD3Trigger = class
    Entity: TD3MapEntity;
    Kind: TD3TriggerKind;
    { Volume in CGE coordinates. }
    Box: TBox3D;
    { "bind": the volume rides with this entity's transformation (nil:
      none); the volume and the master's transformation at bind time, and
      the master's when the volume was last placed }
    Master: TCastleTransform;
    BoxBase: TBox3D;
    MasterStart, LastMaster: TMatrix4;
    { bound to a joint of the master's md5 model ("bindToJoint"): it rides
      with the joint; Oriented: with its rotation too, else only its place }
    JointModel: TObject;
    Joint: String;
    Oriented: Boolean;
    { trigger_hurt: its def_damage }
    DamageDefName: String;
    { Seconds before firing the targets ("delay"), between firings ("wait",
      trigger_multiple) or damages (trigger_hurt). }
    Delay, Wait: Single;
    { Game time when it can fire again. }
    NextTime: Single;
    { "triggerFirst": touching does nothing until it was activated once. }
    WaitingForActivation: Boolean;
    { a trigger_touch logged its first touch }
    Logged: Boolean;
    { "noTouch": only activation fires it. }
    NoTouch: Boolean;
    { trigger_once already fired, or trigger_hurt switched off ("on" "0"). }
    Disabled: Boolean;
    { trigger_hurt damage per hit }
    Damage: Integer;
    { "facing" (trigger_facing, idTrigger_Multi::CheckFacing): the player
      fires it only looking within AngleLimit degrees of FacingDir (its
      axis, Doom 3 coordinates) }
    Facing: Boolean;
    FacingDir: TVector3;
    AngleLimit: Single;
    { "flashlight_trigger" (trigger_flashlight): the flashlight's beam
      touches it, not the player (CONTENTS_FLASHLIGHT_TRIGGER) }
    Flashlight: Boolean;
    { The boxes of its brushes (CGE coordinates), when it has several:
      Doom 3 touches the brushes, not their bounds, so a frame of thin
      brushes around a cage (erebus3's start elevator) fires only for a
      player crossing it, not for one standing inside. Empty: Box alone.
      PartsBase: as BoxBase, at bind time. }
    Parts, PartsBase: array of TBox3D;
    { Placed: moved by its master since the bind, by Placement (from
      BoxBase and PartsBase); touches are tested in that frame, as the
      turned box's bounds would be bigger than the volume (phobos1's
      trigger_once_108 riding the monorail around the bends would take in
      the player 118 units ahead of it) }
    Placed: Boolean;
    Placement, PlacementInv: TMatrix4;
    { trigger_entityname (idTrigger_EntityName): only the entity of this
      name touches it (lowercase; empty: the player) }
    EntityName: String;
    { idTrigger_Multi's touchClient / touchOther: the player touches it
      (not "noClient"), other entities do ("noClient" or "anyTouch":
      activators, moving monsters; phobos1's monorail activator opens
      trigger_once_72's door) }
    TouchClient, TouchOther: Boolean;
    { Whether B collides with the volume (a brush's box). }
    function Touches(const B: TBox3D): Boolean;
    function ContainsPoint(const P: TVector3): Boolean;
    { Where a ray from Origin along Dir enters the volume. }
    function TryRayEntrance(out Hit: TVector3; const Origin, Dir: TVector3): Boolean;
    { The middle of the volume's floor, where a walk touches it: the
      biggest brush's (CGE coordinates). }
    function TouchGoal: TVector3;
    { Moves the parts by Matrix (from the parts at bind time when
      FromBase). }
    procedure TransformParts(const Matrix: TMatrix4; const FromBase: Boolean);
  end;

  { An entity bound to a mover ("bind"): it keeps its placement relative
    to the parent (idEntity::Bind). }
  TD3Binding = class
    Child, Parent: TCastleTransform;
    { Child's transformation relative to the parent's (set at bind time,
      changed by script moves of the child). }
    ChildInParent: TMatrix4;
    { Number of bound ancestors (parents are updated before children). }
    Depth: Integer;
    { bound to a joint of an md5 model (idEntity::BindToJoint): Parent is
      the model's holder; Oriented follows the joint's rotation too, else
      only its position (with the model's axis) }
    JointModel: TD3ModelEntity;
    Joint: String;
    Oriented: Boolean;
    { the func_rotating turning Child, its spin in the child's own frame
      (set when the bindings are sorted) }
    SpinMover: TD3Mover;
  end;

  { An entity moved by script events (idMover's move, moveTo, rotateOnce,
    rotate...). Origin and Angles (pitch, yaw, roll) are Doom 3 ones,
    relative to the master when the entity is bound. }
  TD3ScriptMover = class
    Handle: Integer;
    Transform: TCastleTransform;
    Origin, Angles: TVector3;
    { idMover settings: "time" (seconds), "speed" (units per second, wins
      over time for moves when > 0), "accelTime", "decelTime" }
    MoveTime, MoveSpeed, AccelTime, DecelTime: Single;
    Moving: Boolean;
    MoveFrom, MoveTo: TVector3;
    MoveStart, MoveDuration: Single;
    { rotateOnce / rotateTo (to RotTo) or rotate (RotSpeed per second) }
    Rotating, RotContinuous: Boolean;
    RotFrom, RotTo, RotSpeed: TVector3;
    RotStart, RotDuration: Single;
    { sway (idMover::Event_Sway): the angles swing around SwayBase without
      end, a sine of amplitude SwayAmplitude, SwayQuarter seconds from the
      middle to an end (EXTRAPOLATION_DECELSINE | NOSTOP) }
    Swaying: Boolean;
    SwayBase, SwayAmplitude: TVector3;
    SwayStart, SwayQuarter: Single;
    { bob (idMover::Event_Bob): the origin goes up and down around BobBase
      the same way, BobAmplitude (twice the depth), BobQuarter seconds from
      the middle to an end }
    Bobbing: Boolean;
    BobBase, BobAmplitude: TVector3;
    BobStart, BobQuarter: Single;
    { where it spawned, for restorePosition }
    SpawnOrigin, SpawnAngles: TVector3;
    { startSpline: moving along a curve (control points, Doom 3
      coordinates) instead of a line, turning with its direction }
    Spline: array of TVector3;
    { the curve's length at SplineSteps + 1 even parameter steps (idPhysics_
      Parametric moves along the length: GetTimeForLength) }
    SplineLengths: array of Single;
    SplineYaw0, SplineAngleYaw0: Single;
    { sys.waitFor waits while a move or a single rotation goes on }
    function Busy: Boolean;
  end;

  { An idAnimated entity: an md5 model playing animations when activated
    (func_animate, cin_base...). }
  TD3Animated = class
    Model: TD3ModelEntity;
    { "num_anims": anim1, anim2... played one per activation; 0: "anim" }
    NumAnims, AnimIndex: Integer;
    Activated: Boolean;
    { an idAI with "num_cinematics" (idAI::PlayCinematic): hidden until
      activated, then plays anim1, anim2... one after the other, hides
      after the last (unless "cinematic_no_hide") and fires its targets;
      no AI script runs }
    CinematicAI: Boolean;
    { game time of the current animation's end (-1: none or looping),
      of the "wait" activation (-1: none) }
    DoneTime, ActivateTime: Single;
  end;

  { An animation channel of an actor (ANIMCHANNEL_TORSO, LEGS, HEAD...):
    its animation state (a script function in its own thread) and the
    animation it plays. }
  TD3ActorChannel = class
    Thread: TD3ScriptThread;
    StateName: String;
    PendingFunction: TD3ScriptFunction;
    PendingName: String;
    HasPending: Boolean;
    AnimName: String;
    AnimStart, AnimLength: Single;
    AnimLoop: Boolean;
    { idAnimState::animBlendFrames: set by animState / setBlendFrames,
      taken by the next playAnim / playCycle (AnimBlend: the playing
      anim's, frames at 24 a second) }
    BlendFrames, AnimBlend: Single;
    { overrideAnim: its state doesn't run, it plays the other channel's
      anim (idAnimState::Disable) until an animState on that channel
      enables it again (idAnimState::Enable restarts its state) }
    Disabled: Boolean;
    { its anim came from idleAnim (idAnimState::IsIdle): it follows the
      other channel's action (idActor::SyncAnimChannels) }
    Idle: Boolean;
  end;

  { An idAI entity running its script object (TD3Game.SpawnActors). }
  TD3Actor = class
    { heardSound found the player once (logged) }
    HeardLogged: Boolean;
    Model: TD3ModelEntity;
    Handle: Integer;
    Obj: TD3ScriptObject;
    { the main thread runs init, then the state functions }
    Main: TD3ScriptThread;
    StateName, IdealName: String;
    IdealFunction: TD3ScriptFunction;
    HasIdeal: Boolean;
    { [1..4]: ANIMCHANNEL_TORSO, LEGS, HEAD, EYELIDS (ALL means LEGS) }
    Channels: array [1..4] of TD3ActorChannel;
    { waitAction: the threads waiting until finishAction(name) }
    WaitAction: String;
    { the monster (health, shots) of a scripted monster, nil for characters }
    Monster: TD3Monster;
    { idAI::Event_Burn's SHADERPARM_TIME_OF_DEATH (0: not burning) }
    BurnTime: Single;
    { its meshes with a burn-away stage, alpha tested from BurnTime on }
    BurnMeshes: array of Integer;
    { the burning edges' appearances (one per burning mesh with an edge
      stage, nil without), alpha tested by the edge stage }
    BurnEdges: array of TAppearanceNode;
    { the burning skins' and edges' alpha test thresholds (BurnEffect's
      uniforms; an edge's nil without one) }
    BurnCutoffs, BurnEdgeCutoffs: array of TSFFloat;
    { stopThinking: its threads stopped }
    Thinking: Boolean;
    { the player is its enemy; moving to it }
    HasEnemy, ChaseEnemy: Boolean;
    MeleeRange: Single;
    { frames left before AI_PAIN goes back to false }
    PainFrames: Integer;
    { setTalkState (TALK_OK = 2: the player can talk to it) and the one it
      talks to (setTalkTarget; AI_TALK while there's one) }
    TalkState, TalkTarget: Integer;
    { head looks (idAI::UpdateAnimationControllers): lookAt / lookAtEnemy
      focus on an entity until FocusUntil; LookAngles (pitch down, yaw
      left, from its facing) ease towards it within LookMin / LookMax and
      turn the look_joint joints by their share }
    FocusTarget: Integer;
    FocusUntil: Single;
    LookAngles, LookMin, LookMax: TVector2;
    LookJoints: array of record
      Joint: Integer;
      Scale: TVector2; { pitch, yaw }
    end;
    HeadFocusRate: Single;
    { the body animation applied last (channel:name:start time) }
    BodyKey: String;
    { the torso action played on the model's torso channel while the legs
    walk (name:start time; '' none) }
    TorsoKey: String;
    { movement, Doom 3 coordinates }
    Moving: Boolean;
    Goal, SavedGoal: TVector3;
    SavedMoving: Boolean;
    Yaw, IdealYaw, TurnRate: Single;
    { its way to Goal through the AAS }
    Route: TD3Route;
    { the projectile it holds (create_missile / createMissile) until it
      launches it, nil when none }
    Missile: TD3Projectile;
    { a multiframe melee attack (attack_begin <damage def>,
      chargeAttack): while set, touching the player hurts it once
      (idAI::DirectDamage ends the attack); '' when none }
    Attack: String;
    { idAI's move.moveType (setMoveType): MoveTypeAnim walks,
      MoveTypeFly flies (FlyMove), MoveTypeStatic stays, MoveTypeDead }
    MoveType: Integer;
    { frames it thought; the second one drops it onto the floor (Settled) }
    ThinkFrames: Integer;
    Settled: Boolean;
    { flying: the velocity (Doom 3 coordinates); MoveDirect flies
      straight on with it (MOVE_TO_POSITION_DIRECT: charges) }
    Velocity: TVector3;
    MoveDirect: Boolean;
    { waitMove: its thread waits until the move is done }
    WaitMove: Boolean;
    { fly_speed, fly_offset (above the enemy's eyes), fly_bob_*,
      fly_seek_scale, fly_roll_* / fly_pitch_* (leaning into turns) }
    FlySpeed, FlyOffset, FlyBobStrength, FlyBobHorz, FlyBobVert, FlySeekScale: Single;
    FlyRollScale, FlyRollMax, FlyPitchScale, FlyPitchMax, FlyRoll, FlyPitch: Single;
    constructor Create;
    destructor Destroy; override;
    procedure SetFlag(const AName: String; const Value: Single);
  end;

  { A projectile (idProjectile): fired by a monster (launch_missile and
    the other missile frame commands and script events), it hurts the
    player it reaches and detonates on the world, or bounces. CGE
    coordinates. }
  TD3Projectile = class
    { its entityDef (saved games make it again) }
    DefName: String;
    Position, Velocity: TVector3;
    { created (create_missile, createMissile) and not launched yet: it
      stays at HeldJoint of HeldBy, harmless }
    HeldBy: TD3Actor;
    HeldJoint: String;
    { created by the player's weapon (createProjectile) and not launched
      yet: at its view model's barrel joint (a TD3Weapon) }
    HeldByWeapon: TObject;
    { detonate_on_world / detonate_on_actor (idProjectile reads them as
      bools, missing = false): without them it bounces off (Bounce is the
      speed kept) instead of exploding }
    DetonateOnWorld, DetonateOnActor: Boolean;
    Bounce: Single;
    { idGuidedProjectile (revenant rockets): turns towards the player's
      eyes (when its owner had the player as enemy) by up to TurnMax
      degrees a second, wobbling by RandomScale (pitch, yaw) degrees that
      fade within ClampDist; burstMode stops guiding within BurstDist and
      speeds up by BurstVelocity }
    Guided, SeeksPlayer, BurstMode, UnGuided: Boolean;
    Speed, TurnMax, ClampDist, BurstDist, BurstVelocity: Single;
    { Doom 3 pitch (down), yaw of the flight }
    Pitch, Yaw: Single;
    RandomScale, RandomAngles: TVector2;
    RandomTime: Single;
    { the speed it launches at (its def's velocity) }
    LaunchSpeed: Single;
    { a bouncing one lying on a floor }
    Resting: Boolean;
    { downwards, units per second per second }
    Gravity: Single;
    Fuse, Radius: Single;
    Damage: Integer;
    { its damage def's "push": the impulse on a moveable it hits }
    Push: Single;
    { def_splash_damage (idGameLocal::RadiusDamage): damage at the
      explosion, falling to 0 at SplashRadius }
    SplashDamage: Integer;
    SplashRadius: Single;
    { the splash def's "push" (idGameLocal::RadiusPush) }
    SplashPush: Single;
    { detonate_on_fuse: explode when the fuse ends, else just vanish }
    DetonateOnFuse: Boolean;
    Owner: String;
    { fired by the player's weapon: hits monsters, not the player }
    FromPlayer: Boolean;
    { def_damage, def_splash_damage }
    DamageDefName, SplashDefName: String;
    ExplodeSound: String;
    { a glowing ball (fireballs), nil for bullets }
    Visual: TCastleTransform;
    { smoke_fly: the particles it trails (owned by the game's emitters;
      stopped when it's gone) }
    Trail: TD3ParticleEmitter;
    { model_detonate / smoke_detonate: particles at the explosion }
    DetonateModel, DetonateSmoke: String;
    { mtr_detonate / decal_size: the decal left where it hits the world }
    DetonateDecal: String;
    DecalSize: Single;
    { idProjectile's light while it flies (light_radius > 0: light_color,
      light_offset along its flight, mtr_light_shader), nil without one }
    Light: TCastlePointLight;
    LightOffset: TVector3;
    LightRadius: Single;
    { the light at its explosion (explode_light_radius > 0), fading out
      over explode_light_fadetime }
    ExplodeLightShader: String;
    ExplodeLightColor: TVector3;
    ExplodeLightRadius, ExplodeLightFade: Single;
    destructor Destroy; override;
  end;

  { A projectile's explosion light (idProjectile::Explode): its color
    fades to nothing in FadeTime. }
  TD3FadingLight = class
    Light: TCastlePointLight;
    Color: TVector3;
    Start, FadeTime: Single;
    destructor Destroy; override;
  end;

  { A particle emitter entity (func_emitter, or any entity whose model is
    a .prt): activation toggles it (idFuncEmitter). }
  TD3EmitterEntity = class
    Entity: TD3MapEntity;
    Emitter: TD3ParticleEmitter;
    On: Boolean;
  end;

  TD3FxActionState = record
    { the action's delay plus its random part }
    Delay: Single;
    Started, Done: Boolean;
    ActionStart: Single;
    Emitter: TD3ParticleEmitter;
    Light: TCastlePointLight;
  end;

  { An FX playing (idEntityFx): its decl's actions run from Start. }
  TD3Fx = class
    Decl: TD3FxDecl;
    { the entity it plays on (nil: none) }
    Entity: TD3MapEntity;
    { Doom 3 coordinates }
    Origin: TVector3;
    Axis: TD3Axis;
    Start: Single;
    Actions: array of TD3FxActionState;
    destructor Destroy; override;
  end;

  { A combat node (idCombatNode, ai_attackcone): a spot a monster that
    targets it can attack from, when its enemy is in the node's cone:
    from MinDist to MaxDist along its facing, within fov, between
    MinHeight and MaxHeight. Doom 3 coordinates. }
  TD3CombatNode = class
    Entity: TD3MapEntity;
    { origin + offset }
    Origin, Forward, ConeLeft, ConeRight: TVector3;
    MinDist, MaxDist, MinHeight, MaxHeight: Single;
    { start_off; activation toggles it; markUsed with use_once sets it }
    Disabled, UseOnce: Boolean;
    { idCombatNode::EntityInView for the player with its feet at Feet }
    function PlayerInView(const Feet: TVector3): Boolean;
  end;

  { A moveable (idMoveable: moveable_* entities): a brush entity or static
    model with simple rigid body physics, no spin: it falls (Doom 3's
    gravity), bounces (bouncyness) and comes to rest. Thrown (the vagary,
    throwMoveable, setLinearVelocity) it hurts the player it hits
    (def_damage, scaled by the speed between minDamageVelocity and
    maxDamageVelocity, once a second) while its damage is on. Doom 3
    coordinates. }
  { A spent casing (idDebris from a weapon's def_ejectBrass): it flies
    from the weapon's "eject" joint, bounces (bouncyness, snd_bounce) and
    goes after its fuse. }
  TD3Brass = class
    Holder: TCastleTransform;
    Scene: TCastleScene;
    { "Brass" or "Gib" (logs) }
    Kind: String;
    { CGE, world; Angles and AngularVelocity are Doom 3 degrees }
    Position, Velocity: TVector3;
    Angles, AngularVelocity: TVector3;
    FuseEnd, Bounce, NextSound: Single;
    BounceSound: String;
    Resting: Boolean;
    { "smoke_trail" (gibs: gibwound.prt), stopped when it rests or goes }
    Trail: TD3ParticleEmitter;
    destructor Destroy; override;
  end;

  { A shard of a shattered idBrittleFracture (TD3Game.ShatterFracture):
    its center (CGE, world), the corners around it as they were, how it
    flies and spins, the floor under it. }
  TD3ShardPiece = record
    Center, Velocity, Axis: TVector3;
    Corners: array [0..2] of TVector3;
    Angle, Spin, FloorY: Single;
    Resting: Boolean;
  end;

  { The shards of one shattered surface: one scene, a shape per shape of
    the brush (its appearance copied), the corners moved every frame. }
  TD3ShatterPart = record
    Coord: TCoordinateNode;
    First, Count: Integer;
  end;

  TD3Shatter = class
    Scene: TCastleScene;
    Pieces: array of TD3ShardPiece;
    Parts: array of TD3ShatterPart;
    Age: Single;
    Name: String;
    destructor Destroy; override;
  end;

  TD3MiscKind = (ekBarrel, ekFracture, ekDamagable, ekForceField, ekShaking,
    ekEarthQuake, ekActivator, ekShockwave, ekHarvest, ekSecurityCamera, ekPhantom, ekTimer);

  { One of the smaller entity classes (doom3world_entities.inc):
    idExplodingBarrel, idBrittleFracture, idDamagable, idForceField,
    idShaking, idEarthQuake, idActivator, idShockwave. }
  { A mover with a "damage" key (idMover's damage): when it moves into a
    monster, the monster is crushed (idMover::Event_PartBlocked,
    damage_moverCrush times the key). Doom 3 pushes the monster first and
    crushes it only when the push is blocked; the port doesn't push
    monsters with movers, so any overlap with a moving part crushes. }
  TD3Crusher = record
    Entity: TD3MapEntity;
    Transform: TCastleTransform;
    Last: TMatrix4;
    HasLast: Boolean;
    Damage: Integer;
  end;

  TD3MiscEntity = class
    Entity: TD3MapEntity;
    { its brush entity or static model, nil without one }
    Brush: TD3BrushEntity;
    { shaking: what turns (the brush entity's scene, or an md5 model's
      holder) }
    Shaken: TCastleTransform;
    { shaking a bound entity: its place in its master at the start, the
      matrix last set (a script's bind since then takes a new start) }
    ShakeBase, ShakeLast: TMatrix4;
    ShakeBaseSet: Boolean;
    Kind: TD3MiscKind;
    Health, Count: Integer;
    { idPhantomObjects: the moveables it throws and the game time of each
      throw (0: thrown) }
    PhantomTargets: array of TObject; { TD3Moveable }
    PhantomTimes: array of Single;
    { Dead: exploded / shattered / used up. On: the force field, the
      shaking, the activator, the shockwave or the random earthquake runs;
      a fracture can break. }
    Dead, On, Burning, Disabled: Boolean;
    { force fields: the volume (CGE), 0 uniform / 1 explosion / 2
      implosion, the velocity (Doom 3; X the strength for modes 1 and 2);
      shaking: the angles' speeds }
    Box: TBox3D;
    Mode: Integer;
    Force: TVector3;
    BaseRotation: TVector4;
    { game times: a barrel's explosion, a force field's end, the next
      random quake, when it can be triggered / damaged again, a hidden
      damagable's return / a quake's shaking end, a shockwave's start }
    ExplodeTime, OffTime, NextTime, NextTriggerTime, ShowTime, StartTime: Single;
    Phase, LastRadius: Single;
    { idSecurityCamera: its angles now (Doom 3), the sweep's start yaw,
      start and end times, the reverse direction, the alert mode
      (0 scanning, 1 losing interest, 2 alert, 3 activated: shaderParm7),
      when the sweep stopped, and the one posted event (CamEvent at
      CamEventTime: 1 pause, 2 reverse, 3 alert, 4 continue) }
    CamAngles: TVector3;
    CamYaw, CamSweepStart, CamSweepEnd, CamStopSweeping, CamEventTime: Single;
    CamNegative, CamSweeping: Boolean;
    CamAlert, CamEvent: Integer;
    { where the last damage hit it, from where (CGE; HitDir zero for a
      splash): the fracture's shards fly away from there }
    HitPoint, HitDir: TVector3;
    { a barrel's splash radius (its def_splash_damage's "radius"), 0 not
      looked up yet }
    SplashRadius: Single;
  end;

  TD3Moveable = class
    Brush: TD3BrushEntity;
    Velocity: TVector3;
    AtRest, WasBound: Boolean;
    { idPhysics_RigidBody's dropToFloor: put on the floor at the first
      update (not "nodrop", not after a load) }
    DropPending: Boolean;
    Bounce, MinDamageVelocity, MaxDamageVelocity: Single;
    DamageDef: String;
    { damage on (not with damageWhenActive until enabled); DamageUntil > 0
      turns it off then (enableDamage: 2.5 s) }
    CanDamage: Boolean;
    DamageUntil, NextDamageTime: Single;
    { half its bounds, and their center from its origin (local, unrotated) }
    HalfSize, CenterOffset: TVector3;
    { "mass" (idMoveable: 100): a push of P changes its speed by P / Mass }
    Mass: Single;
    { thrown by the player (the grabber): it hurts monsters until then }
    ThrownUntil: Single;
    { the player's last push of it was logged then }
    PushLogTime, BlockLogTime, HitLogTime: Single;
    { the player's floor now (its scene collides) }
    StoodOn: Boolean;
    { its spin (Doom 3 world, radians a second; idPhysics_RigidBody's
      angular velocity): from off-center bounces and the floor's friction }
    AngVel: TVector3;
    { idMoveable::Event_Activate's delays: what it is set to when FTime
      gets there (0: nothing waits) }
    VelocityAt, AngVelAt: Single;
    VelocityThen, AngVelThen: TVector3;
    { at rest on a floor, turning onto the face it falls on (Doom 3 world: the
      floor's height under it) }
    Settling: Boolean;
    SettleFloor: Single;
    { which of its local axes (0..5: +x, +y, +z, -x, -y, -z) points up:
      at the spawn and the last rest }
    UpAxis: Integer;
    function Origin: TVector3;
    { a direction of its own (Doom 3 local) turned like it is now }
    function Turned(const V: TVector3): TVector3;
    { half its bounds' size along the world's axes, turned as it is }
    function WorldHalfSize: TVector3;
    function Center: TVector3;
    { its local axis (0..5) that is up when it has fallen over, and how far
      it is from it (radians): the one with the largest part of the world's
      up over its half size, so a thin door standing up falls flat once it
      leans further than its center over its edge }
    function NearestUpAxis(out Angle: Single): Integer;
  end;

  { An item (idItem, idMoveableItem, idItemPowerup, idPDAItem...): touched
    by the player, it gives its inv_* keys (health, armor, ammo_*,
    weapon...) and disappears. Its model is a static model or brush entity
    (Brush, nil without one). }
  TD3Item = class
    Entity: TD3MapEntity;
    Brush: TD3BrushEntity;
    { the box touching picks it up (Doom 3 coordinates, world) }
    Box: TBox3D;
    PickedUp: Boolean;
    { idMoveableItem: its physics (shots and explosions push it), its
      pickup box relative to its origin (it follows it) }
    Moveable: TD3Moveable;
    BoxRel: TBox3D;
    { triggerFirst / no_touch: not until triggered }
    CanPickUp: Boolean;
    Spin: Boolean;
    { where it was placed (spinning items bob around it), Doom 3 }
    SpawnOrigin: TVector3;
    { the entity number (idItem::Think's bob speed) }
    Number: Integer;
  end;

  { A light fading in or out (idLight::FadeIn / FadeOut). }
  TD3LightFade = record
    Light: Integer;
    From, Target, Start, Duration: Single;
  end;

  TD3PendingTargets = record
    Time: Single;
    { activate the targets of this entity }
    Entity: TD3MapEntity;
  end;

  { An fx entity's posted event (idEntityFx): at Time, activate it
    (EV_Activate) or, Clear, end its effect (Event_ClearFx: play again,
    restart later or remove itself). }
  TD3FxEntityTimer = record
    Time: Single;
    Entity: TD3MapEntity;
    Clear: Boolean;
  end;

  { A damage def's screen blob (idPlayerView's screenBlob_t): a material
    drawn on the 640 x 480 screen, fading out from Start to Finish. }
  TD3ScreenBlob = record
    Material: String;
    X, Y, W, H: Single;
    Start, Finish: Single;
  end;

  TD3WeaponStatus = (wsHolstered, wsRising, wsLowering, wsReady, wsOutOfAmmo, wsReload);
  { the player body's torso channel (ai_player.script's Torso_* states) }
  TD3TorsoState = (tsNone, tsIdle, tsFire, tsAim, tsReload, tsRaise, tsLower, tsPain);

  { The player's weapon (idWeapon): its entityDef (def_weaponN of the
    player def) runs its script object (weapon_pistol...) with the idWeapon
    events, its view model (model_view) follows the view. Without a script
    object it fires the built-in pistol (TD3Game.Fire). }
  TD3Weapon = class
    Slot: Integer;
    DefName: String;
    Def: TStringList;
    Obj: TD3ScriptObject;
    { owned by the script VM }
    Thread: TD3ScriptThread;
    StateName, IdealName: String;
    IdealFunction: TD3ScriptFunction;
    HasIdeal: Boolean;
    Status: TD3WeaponStatus;
    { ammoType ('' = none: fists), ammoRequired per shot (0: no ammo
      needed), clipSize (0: no clip) }
    AmmoType: String;
    AmmoRequired, ClipSize: Integer;
    ProjectileDef, MeleeDef: String;
    MeleeDistance: Single;
    { the view model (nil without model_view): at the player's eye, turned
      with the view }
    Holder: TCastleTransform;
    View: TD3Md5Instance;
    { the world model (model_world) in the body's hand (joint_attach), seen
      in third person; nil without one or without a body }
    WorldHolder: TCastleTransform;
    World: TD3Md5Instance;
    AttachJoint: String;
    { createProjectile: the projectile held until launchProjectiles }
    HeldProjectile: TD3Projectile;
    { def_ejectBrass and ejectBrassDelay (s): brass after each launch }
    BrassDef: String;
    BrassDelay: Single;
    { game time when the playing anim ends (animDone), 0 for cycles }
    AnimDoneTime: Single;
    BlendFrames: Integer;
    Shots: Integer;
    { drawn see-through (invisibility), and the shapes' alpha modes before }
    Invisible: Boolean;
    SavedAlphaModes: array of TAlphaMode;
    { muzzle kick (idWeapon::MuzzleRise): each shot pushes KickEndTime by
      KickTime, up to KickMaxTime ahead; the view model turns by
      KickAngles (pitch, yaw, roll) and moves back by KickOffset, scaled
      by the time left }
    KickEndTime, KickTime, KickMaxTime: Single;
    KickAngles, KickOffset: TVector3;
    { the muzzle flash light (flashColor, flashRadius: 0 = none,
      flashTime) at the view model's "flash" joint; FlashStart is the
      game time of the last shot (its materials' parm4 is -FlashStart) }
    FlashColor: TVector3;
    FlashRadius, FlashTime, FlashStart: Single;
    { the view model's lag behind turns and moves
      (weaponAngleOffsetAverages / Scale / Max, weaponOffsetTime / Scale) }
    AngleOffsetAverages, AngleOffsetScale, AngleOffsetMax: Single;
    OffsetTime, OffsetScale: Single;
    destructor Destroy; override;
    procedure SetFlag(const AName: String; const Value: Boolean);
    function Flag(const AName: String): Boolean;
    { the script runs it (else the built-in pistol) }
    function Scripted: Boolean;
    { its script object: "weapon_scriptobject" (idWeapon::GetWeaponDef),
      else "scriptobject" }
    function ScriptObjectName: String;
  end;

  { An emitter of an md5 model's "deform particle" mesh (R_ParticleDeform
    on a dynamic model: the lost soul's lost_fire1): the mesh's triangles,
    moved with the pose every frame. }
  TD3Md5DeformEmitter = class
    Model: TD3ModelEntity;
    Emitter: TD3ParticleEmitter;
    MeshIndex: Integer;
    Joint: String;
    { an idAI "smokeParticleSystem": at the joint, with the joint's axis }
    AtJoint: Boolean;
    { the name a script's startEmitter gave it (stopEmitter finds it) }
    ScriptName: String;
    JointIndex: Integer;
  end;

  { An idActor's def_attach entity (idActor::SetupAttachments): a prop
    (a soldier's machine gun, a PDA, a chair) bound to one of its joints,
    shown and hidden with it. }
  TD3Attachment = class
    Owner, Model: TD3ModelEntity;
    { a static model's (a PDA's .lwo) instead of Model }
    Brush: TD3BrushEntity;
  end;

  TD3Game = class
  strict private
    FMap: TDoom3Map;
    FAttachments: specialize TObjectList<TD3Attachment>;
    FMovers: specialize TObjectList<TD3Mover>;
    FElevators: specialize TObjectList<TD3Elevator>;
    { lights bound to a mover ("bind"): the light, its master, the master's
      transformation and the light's pose at bind time }
    FLightBindings: array of record
      Light: Integer;
      Master: TCastleTransform;
      MasterStart, LastMaster, Matrix0: TMatrix4;
      Location0: TVector3;
      { bound to a joint of the master's md5 model (bindToJoint: alphalabs3's
        crane_light on the claw), oriented or only placed by it }
      MasterName: String;
      JointModel: TD3ModelEntity;
      Joint: String;
      Oriented: Boolean;
    end;
    { idAFEntity_ClawFourFingers (alphalabs3's crane): the four fingers'
      hinges (claw1..claw4 of its articulated figure) steered towards an
      angle at 0.5 degrees a game tic (setFingerAngle, stopFingers) }
    FClaws: array of record
      Model: TD3ModelEntity;
      Joints: array[0..3] of Integer;
      Axes: array[0..3] of TVector3;
      Angle, Target: Single;
    end;
    { other entities without a scene bound to a mover (func_activator,
      targets...): where they are is the master's movement since the bind
      applied to their origin (EntityOriginNow) }
    { func_shoot_projectile (idFuncShootProjectile): on, it launches its
      def_projectile towards its first target every spawn_delay_ms }
    { where the player's feet touched triggers last frame: a long frame's
      move is swept in steps (Doom 3 touches them at every 1/60 s tic, so
      it never jumps over a thin one: le_enpro2's trigger_once_23, 8 thick) }
    FTriggerFeet: TVector3;
    FTriggerFeetSet: Boolean;
    FShooters: array of record
      Entity: TD3MapEntity;
      Active: Boolean;
      NextTime, Delay, Speed: Single;
      Dir: TVector3;
      DefName: String;
    end;
    FPointBindings: array of record
      Entity: TD3MapEntity;
      Master: TCastleTransform;
      MasterStartInv: TMatrix4;
    end;
    FMonsters: specialize TObjectList<TD3Monster>;
    FSpeakers: specialize TObjectList<TD3Speaker>;
    { fadeSound fades of script sounds (FScriptSounds keys) }
    FSoundFades: array of TD3SoundFade;
    FSounds: specialize TObjectDictionary<String, TCastleSound>;
    { the file of each sound shader played last (no repeats when it has
      several: idSoundShader's random choice) }
    FSoundLastFile: specialize TDictionary<String, Integer>;
    { SoundEnvelope's results by sound URL }
    FSoundEnvelopes: specialize TDictionary<String, TD3Envelope>;
    FScriptLights: specialize TObjectList<TD3ScriptLight>;
    FLightSounds: array of TD3LightSound;
    { sound occlusion: each portal's shortest way to the listener (crossing
      it), for FSoundDistListener at game time FSoundDistTime; the portals
      of each area }
    FSoundPortalDist: array of Single;
    { the listener's area's portal each portal's shortest way starts with }
    FSoundPortalFirst: array of Integer;
    FSoundPortalLogged: Integer;
    FSoundAnchorLogged: Integer;
    FAreaPortals: array of array of Integer;
    FSoundDistListener: TVector3;
    FSoundDistTime: Single;
    FSoundDistValid: Boolean;
    { sounds shaking the view ("shakes"): where, how much, how far, until }
    FShakes: array of record
      Position: TVector3;
      Amplitude, Radius, EndTime: Single;
    end;
    FShakeAngles: TVector3;
    { the portal graph for sounds (built at the first use) }
    FSoundOcclusionTime: Single;
    FTriggers: specialize TObjectList<TD3Trigger>;
    { map entities by lowercase name }
    FEntities: specialize TDictionary<String, TD3MapEntity>;
    FPending: specialize TList<TD3PendingTargets>;
    FBindings: specialize TObjectList<TD3Binding>;
    FBindingsSorted: Boolean;
    FScript: TD3ScriptVM;
    FScriptHost: TD3ScriptHost;
    { entity handles of scripts: index in FMap.MapFile.Entities + 1 }
    FHandles: specialize TDictionary<String, Integer>;
    FScriptMovers: specialize TObjectDictionary<Integer, TD3ScriptMover>;
    { cinematics: the playing camera anim (idCameraAnim) or camera view
      (idCameraView) }
    FCameraAnims: specialize TObjectDictionary<String, TD3CameraAnim>;
    FCameraEntity: TD3MapEntity;
    FCameraAnim: TD3CameraAnim;
    FCameraStart: Single;
    { The game time a camera ended at, while its targets start: a camera
      they start counts from then, not from the frame's time (a long frame
      overshot the end and every later camera and fade came that late;
      Doom 3 checks at every 1/60 s tic). -1 otherwise. }
    FCameraChainTime: Single;
    { How late the event being run is (a frame command of a long frame):
      a fade it starts counts from its moment. }
    FEventLate: Single;
    FCameraOffset: TVector3;
    FCameraCycles: Integer;
    { skipping a cinematic also skips the cameras started by it until then }
    FSkipUntil: Single;
    { a skip runs the game fast (TViewPlay.Update steps it) until the
      cinematic ends, like Doom 3's skipCinematic; FSkipStart and
      FSkipMaxTime are game times }
    FSkipping, FSkipRanOut: Boolean;
    FSkipStart, FSkipMaxTime, FSkipVolume: Single;
    FSkipTimer: TTimerResult;
    { screen fade (idPlayerView::Fade) }
    FFadeFrom, FFadeTo: TVector4;
    FFadeStart, FFadeTime: Single;
    FTeleportPending: Boolean;
    { a teleport with "visualEffect" seconds through its "visualView"
      camera (idPlayerStart::TeleportPlayer's private camera view), then
      the exit (idPlayer::Event_ExitTeleporter) }
    FTeleportExit, FTeleportView: TD3MapEntity;
    FTeleportExitTime: Single;
    FTeleportPos: TVector3;
    FTeleportYaw: Single;
    FLightFades: specialize TList<TD3LightFade>;
    FAnimated: specialize TObjectList<TD3Animated>;
    FActors: specialize TObjectList<TD3Actor>;
    { torso actions played over walking legs, logged (the first 10) }
    FTorsoSplitLogs: Integer;
    { FActors by script handle (FindActor: scripts ask it for every event
      on an entity; the list has hundreds) }
    FActorByHandle: specialize TDictionary<Integer, TD3Actor>;
    FProjectiles: specialize TObjectList<TD3Projectile>;
    FFadingLights: specialize TObjectList<TD3FadingLight>;
    { the map's AAS for monsters of the player's size (maps/<map>.aas48),
      nil when the map has none: then monsters walk straight }
    FAas: TD3AasFile;
    { those for other sizes, by extension (nil: the map has none) }
    FAasFiles: TStringList;
    { what is around the monster that moves }
    FMonsterSoup: TD3ClipSoup;
    { the areas seen from the player's eye in every direction (closed doors
      block), every PvsInterval s, and when it was computed }
    FPvs: Doom3Portals.TD3BoolArray;
    { the areas connected to the player's through open portals (closed
      doors separate them), every PvsInterval }
    FConnected: Doom3Portals.TD3BoolArray;
    { idGameLocal::AlertAI: the actor that made a noise (a shot, an impact)
      and the frame until which the AI hears it (scripts' heardSound). By
      frame, like Doom 3 and Chocolate DOOM-3-BFG: the BFG edition counted
      game milliseconds, so the alert was gone before the AI looked. }
    FFrameNum: Int64;
    FAlertFrame: Int64;
    FAlertHandle: Integer;
    procedure AlertAI(const Handle: Integer);
    function AlertEntity: Integer;
    { idGameLocal::InPlayerPVS for a CGE point: its area is in the view
      set of the player's eye (true while the set isn't known) }
    function InPlayerPvs(const Pos: TVector3): Boolean;
  private
    { the map's box (CGE coordinates, empty until a moveable needs it):
      moveables leaving it stop (idPhysics_RigidBody's world bounds) }
    FWorldBox: TBox3D;
    FPvsTime, FPvsFull: Single;
    FPvsEye: TVector3;
    FPvsArea: Integer;
    FGuiReach: Boolean;
    FGuiReachTime: Single;
    FGuiReachEye: TVector3;
    FPvsValid: Boolean;
    FDormantCount: Integer;
    procedure UpdatePvs(const Eye: TVector3);
    { idEntity::CheckDormant for a monster or a scripted AI: True (and
      ME.Dormant) when it was out of the player's PVS for DormantDelay s }
    function CheckDormant(const ME: TD3ModelEntity): Boolean;
  private
    { FAas's reachabilities into each area (PlayerRoute) }
    FAasIncoming: array of array of Integer;
    { per portal area: the "location" of the info_location spread there
      ('' = none), see SpreadLocations }
    FLocations: array of String;
    FCombatNodes: specialize TObjectList<TD3CombatNode>;
    FMoveables: specialize TObjectList<TD3Moveable>;
    FMisc: specialize TObjectList<TD3MiscEntity>;
    { the last clearance of a target_givesecurity }
    FSecurity: String;
    FItems: specialize TObjectList<TD3Item>;
    { PrepareWeaponViews' view models (hidden, under FPreparedViewsHolder):
      their textures stay loaded for the weapons' own view models }
    FPreparedViews: specialize TObjectList<TD3Md5Instance>;
    FPreparedViewsHolder: TCastleTransform;
    { the player's inventory (idInventory): weapons by slot (def_weaponN of
      the player def), ammo by ammo class, each weapon's clip (-1: full
      when first used) }
    FPlayerDef: TStringList;
    FAmmo: specialize TDictionary<String, Integer>;
    FCarried: TStringList;
    FWeapon: TD3Weapon;
    FIdealSlot: Integer;
    { the player's movement for the view weapon (idPlayer::BobCycle):
      velocity (Doom 3), horizontal speed, bob cycle (0..256), its sine,
      the view angles smoothed (gun lag), movement changes (view space) }
    FPrevEye: TVector3;
    FHasPrevEye: Boolean;
    FPlayerVelocity: TVector3;
    FXYSpeed, FBobCycle, FBobFracSin: Single;
    FSmoothedView: TVector2;
    FHasSmoothedView: Boolean;
    FAccelTimes: array [0..15] of Single;
    FAccelDirs: array [0..15] of TVector3;
    FAccelCount: Integer;
    FMuzzleFlashPos: TVector3;
    FLastPresentTime: Single;
    { the view's bob (Doom 3 offset, angles: pitch, yaw, roll) and the last
      landing (idPlayer's landChange, landTime) }
    FViewBob, FViewBobAngles: TVector3;
    FLandChange, FLandTime, FWeaponLand: Single;
    { the last step up (idPlayer's stepUpDelta, stepUpTime) and the fall
      going on (from FFallStartZ, Doom 3 z of the eye) }
    FStepUpDelta, FStepUpTime: Single;
    { damage feedback (idPlayerView): the head kick, blobs, the last damage
      and pain times }
    FKickAngles: TVector3;
    FKickFinish, FLastDamageTime, FPainDebounce, FLastArmorPulse: Single;
    { double vision's end (idPlayerView's dvFinishTime) and the knockback
      (Doom 3 velocity); FKnockAir while it carries the player up and
      down again, FKnockRise above where it took off }
    FDvFinish: Single;
    FKnockVel: TVector3;
    { idPhysics_Player's PMF_TIME_KNOCKBACK: seconds left without friction }
    FKnockTime: Single;
    FKnockAir: Boolean;
    { the knockback is the player's new velocity (a force field, a
      teleport's exit), not added to it }
    FKnockReplace: Boolean;
    FPlayerPhysics: TD3PlayerPhysics;
    { the collision model's polygons for it, and which are in each 128
      wide cell }
    FClipModel: TObject;
    FClipPolys: array of TD3ClipPoly;
    FClipGrid: array of array of Integer;
    FClipGridMin: TVector3;
    FClipGridW, FClipGridH: Integer;
    FClipStamp: Cardinal;
    FKnockRise, FKnockPeak: Single;
    { stamina (idPlayer::AdjustSpeed): seconds of running left, and how far
      running is from walking (0) to running (1) }
    FStamina, FRunFraction: Single;
    FNoStamina: Boolean;
    { the player's body (the player def's "model"): seen in third person }
    FPlayerModel: TD3Md5Instance;
    FPlayerHolder: TCastleTransform;
    FPlayerAnim: String;
    { crouching (idPhysics_Player::CheckDuck) and the eye's height over the
      feet, easing to the crouched / standing / dead one (idPlayer::Think) }
    FCrouched: Boolean;
    FEyeHeight: Single;
    { the body's crouch state (its crouch_down / crouch_up played), and a
      transition anim playing }
    FBodyCrouched, FBodyTransition: Boolean;
    { the body's torso channel (ai_player.script's torso states): what it
      plays, and a shot / melee to show }
    FTorsoState: TD3TorsoState;
    FTorsoPrefix: String;
    FPlayerFired: Boolean;
    FTorsoPainAge: Single;
    { brass, and when the current weapon ejects the next (-1: none) }
    FBrass: specialize TObjectList<TD3Brass>;
    FShatters: specialize TObjectList<TD3Shatter>;
    FBrassDue: Single;
    { the dead body's ragdoll (nil: none) }
    FRagdoll: TD3Ragdoll;
    FHangingFigures: specialize TObjectList<TD3Ragdoll>;
    { the dead player was gibbed: no body, no ragdoll }
    FPlayerGibbed: Boolean;
    { the direction of the last hit's force (CGE, zero: none) }
    FLastDamageDir: TVector3;
    { the shot whose world model flash was logged }
    FWorldFlashLogged: Single;
    { powerups' end times (game time; 0: off) }
    FPowerupEnd: array [0..7] of Single;
    { doom3world_d3xp.inc: the air supply (idPlayer::UpdateAir), the
      areas of the info_vacuum entities and the portals that block air }
    FAirTics, FLastAirDamage, FAirCheckTime: Single;
    FAirless, FAirCheckResult: Boolean;
    FAirEvent: String;
    FVacuumAreas: array of Integer;
    FVacuumBlocked: array of Boolean;
    { sys.trace's last result; sys.setSpawnArg's arguments }
    FTraceFraction: Single;
    FTraceEnd, FTraceNormal: TVector3;
    FTraceEntity: Integer;
    FSpawnArgs: TStringList;
    { func_fx entities a script spawned with "start": they play at the
      next update, where the script has put them by then }
    FSpawnedFx: array of TD3MapEntity;
    FFlashlightBeamLit: Boolean;
    FRouteIgnoredDamage: TStringList;
    FRouteInvulnerable: Boolean;
    FFlashlightBeamDir: TVector3;
    { d3xp's info_portalsky the sky viewport looks from (nil: none) }
    FPortalSky: TD3MapEntity;
    { movers scripts spawned (comm1's pipes), for the log }
    FSpawnedMovers: Integer;
    FSpawnedEmitters, FSpawnedStatics: Integer;
    FStreamedSounds: Integer;
    { what scripts spawned (sys.spawn; not owned: the map's entities), in
      that order, and the names of those removed since (lowercase): saved
      games make them again }
    FScriptSpawned: specialize TList<TD3MapEntity>;
    FRemovedSpawned: TStringList;
    { every entity removed (lowercase, sorted): the census }
    FRemovedNames: TStringList;
    { the grabber (idGrabber): on, what it holds, since when, the last throw }
    FGrabEnabled: Boolean;
    FGrabbed: TD3Moveable;
    { the grabber's catch when it isn't a moveable: a projectile (it stays
      in front of the eye, then flies the player's) or a small monster
      (idGrabber::grabbableAI: it stops, then dies thrown) }
    FGrabbedProjectile: TD3Projectile;
    FGrabbedMonster: TD3Monster;
    FGrabStart, FGrabFired, FGrabDistance: Single;
    FPreviousWeaponName: String;
    FBlobs: array of TD3ScreenBlob;
    FFalling: Boolean;
    FFallStartZ: Single;
    FAttackPulse: Single;
    FReloadRequested: Boolean;
    { script sounds: sound sources by entity handle, playing sounds by
      "handle:channel" }
    FSoundSources: specialize TDictionary<Integer, TCastleSoundSource>;
    FSoundTransforms: specialize TObjectList<TCastleTransform>;
    FScriptSounds: specialize TObjectDictionary<String, TCastlePlayingSoundSource>;
    { trigger_count activations so far, by lowercase name }
    FCounts: specialize TDictionary<String, Integer>;
    { idTrigger_Multi without a volume (trigger_relay...): the game time
      before which an activation does nothing ("wait"; 1E30: "wait" -1,
      fired once and removed), by lowercase name; -1: "triggerFirst" used up }
    FRelayNext: specialize TDictionary<String, Single>;
    { the actor whose main thread just yielded on setState (ScriptSwitchState) }
    FStateSwitch: TD3Actor;
    { classes whose activation is not supported yet (logged once) }
    FUnsupported: TStringList;
    { the one-shot emitters' names seen this map (the first of each logged) }
    FOneShotSeen: TStringList;
    { md5 models whose deform particles were logged }
    FMd5DeformLogged: TStringList;
    { particle systems: all emitters (owned), the emitter entities, the
      FX playing }
    FEmitters: specialize TObjectList<TD3ParticleEmitter>;
    FMd5Deforms: specialize TObjectList<TD3Md5DeformEmitter>;
    FEmitterEntities: specialize TObjectList<TD3EmitterEntity>;
    FFx: specialize TObjectList<TD3Fx>;
    { idEntityFx entities' posted events, and the ones that removed
      themselves (lowercase names, sorted) }
    FFxTimers: specialize TList<TD3FxEntityTimer>;
    FFxGone: TStringList;
    { lights broken by a trigger ("break") or damage (idLight::BecomeBroken) }
    FBrokenLights: TStringList;
    { movers with a "damage" key, found at the first update after a spawn }
    FRideFrom: TCastleTransform;
    FRideLocal, FRideEye: TVector3;
    FCrushers: array of TD3Crusher;
    FCrushersFound: Boolean;
    FDecals: TD3DecalSystem;
    { player information (PDAs, objectives, tips, radio chatter, fades) }
    FPdas, FEmails, FVideos: TStringList;
    FObjectives: array of TD3Objective;
    FMissionObjective: String;
    FTipTitle, FTipText: String;
    FTipTime: Single;
    FTipPos: TVector3;
    FObjectiveNotice, FObjectiveNoticeTitle, FObjectiveNoticeText: String;
    FObjectiveNoticeTime: Single;
    FObjectiveNoticePos: TVector3;
    { objective entities to remove (idObjective::Event_GetPlayerPos and
      Event_HideObjective): the player's place 2 s after the trigger, then
      removed once the player is 64 units from it }
    FObjectiveRemovals: array of record
      Entity: TD3MapEntity;
      Time: Single;
      Pos: TVector3;
      PosSet: Boolean;
    end;
    FRadioUntil: Single;
    FRadioEntity: TD3MapEntity;
    FFovFrom, FFovTo, FFovStart, FFovTime: Single;
    FEntityFades: specialize TList<TD3EntityFade>;
    FInfluences: specialize TObjectList<TD3Influence>;
    FPdaPlaying: TCastlePlayingSoundSource;
    { idPlayer's influenceActive (1: no weapon, no monster damage; 2: no
      moving; 3: slow), influenceMaterial over the view, fading in within
      influenceRadius of FInfluencePos (Doom 3 coordinates) }
    FInfluenceLevel: Integer;
    FInfluenceMaterial: String;
    { skinVision: the player's skin meanwhile }
    FInfluenceSkin: String;
    FInfluenceRadius: Single;
    FInfluencePos: TVector3;
    FEndLevelMap: String;
    { idPlayer's hiddenWeapon: the level's "no_Weapons", target_enableweapons
      ("disable"), the player's disableWeapon: lowered, no attacks }
    FWeaponsDisabled: Boolean;
    { Resurrection of Evil's bloom (idPlayer::bloomEnabled, bloomSpeed,
      bloomIntensity: the scripts' toggleBloom / setBloomParms) }
    FBloomEnabled: Boolean;
    FBloomSpeed, FBloomIntensity: Single;
    { a weapon to select after target_enableweapons (0.5 s later) }
    FSelectWeaponName: String;
    FSelectWeaponAt: Single;
    FOnFlashlight: TD3BoolEvent;
    { Doom 3 BFG's armor mounted flashlight (idPlayer::flashlight,
      UpdateFlashlight): on, on before a cinematic, the battery (seconds of
      light left), this frame's low battery flicker }
    FMountedFlashlight: Boolean;
    FMountedLightOn, FMountedOnBeforeCinematic, FMountedInCinematic, FMountedFlicker: Boolean;
    { sys.setShaderParm calls that changed a global since the map's start }
    FShaderGlobalSets: Integer;
    FFlashlightBattery: Single;
    FOnEndLevel: TD3MessageEvent;
    FOnCheckpoint: TD3MessageEvent;
    { the interactive GUI the player looks at (idPlayer::focusUI) }
    FTalkFocus: TD3Actor;
    FTalkAttackDown: Boolean;
    FGuiFocus: TD3GuiSurface;
    FGuiAttackDown: Boolean;
    FGuiClicks: Integer;
    FTime: Single;
    { the game time script events start moves at: FTime, or the tic a
      thread waiting on a mover runs at (MoverWaitTics) }
    FScriptNow: Single;
    FPlayerEye: TVector3;
    FOnMessage: TD3MessageEvent;
    FFireCooldown: Single;
    FDeadTime: Single;
    procedure Message(const S: String);
    procedure SpawnEmitters;
    procedure SpawnParticleDeforms;
    procedure AddMd5ParticleDeforms(const ME: TD3ModelEntity);
    procedure UpdateMd5ParticleDeforms;
    { idActor::SetupAttachments / Attach: ME's def_attach entities spawned
      at their joints (offset by their origin in ME's axis, turned by their
      angles in the joint's) and bound there. The number spawned. }
    function SpawnAttachments(const ME: TD3ModelEntity): Integer;
    { attachments shown, hidden and removed with their actor }
    procedure UpdateAttachments;
    { func_portal (idFuncPortal): blocks the visibility portal in its
      bounds while on ("start_on"), activation toggles it }
    procedure FadeScriptSound(const E: TD3MapEntity; const Handle, Channel: Integer;
      const Decibels, Seconds: Single);
    procedure UpdateSoundFades;
    procedure SpawnFuncPortals;
    { env_ragdoll_* (idAFEntity_Generic / _WithAttachedHead, "sleep" 1):
      the map's "body <name>" keys hold each figure body's place and angles;
      the md5 pose from them (each body's joints moved with it) }
    procedure PoseEnvRagdolls;
    { idAFEntity_Generic models bound to a master (env_swinglight_*: a lamp
      on its chain under a swaying mover): the figure simulated, hanging
      from its "world" constraints held by the master (TD3Ragdoll's
      Hanging), so the lamp swings behind its mover instead of turning
      rigidly with it. Env CD3_HANGING_AF=0 off. }
    procedure SpawnHangingFigures;
    procedure UpdateHangingFigures(const SecondsPassed: Single);
    procedure SetFuncPortal(const E: TD3MapEntity; const Blocked: Boolean);
    function AddEmitter(const DeclName: String; const Origin: TVector3; const Axis: TD3Axis;
      const OneShot: Boolean; const Who: String): TD3ParticleEmitter;
    function EmitterEntityOf(const E: TD3MapEntity): TD3EmitterEntity;
    function SpawnEmitterEntity(const E: TD3MapEntity; const ModelName: String): TD3EmitterEntity;
    procedure StartActorEmitter(const ME: TD3ModelEntity; const AName, JointName, Particle: String);
    procedure StopActorEmitter(const ME: TD3ModelEntity; const AName: String);
    procedure BuildSpawnedEntity(const Other: TD3MapEntity; const Restoring: Boolean);
    function NameOfTransform(const T: TCastleTransform): String;
    { sys.trace's ray: the first hit that isn't Pass's entity or bound to
      it (idClip::Translation's passEntity and its team), with the entity
      it belongs to (0: none, the world's handle for the map's own
      surfaces) }
    function ScriptTrace(const Start, Stop: TVector3; const Pass: Integer;
      out Fraction: Single; out Normal: TVector3; out Entity: Integer): Boolean;
    procedure ActivatePhantom(const M: TD3MiscEntity);
    procedure UpdatePhantom(const M: TD3MiscEntity);
    procedure UpdateParticles;
    { idEntityFx entities: their posted activations and ends }
    procedure UpdateFxEntities;
    procedure UpdateShooters;
    procedure ActivateShooter(const E: TD3MapEntity);
    procedure PostFxEntity(const E: TD3MapEntity; const Time: Single; const Clear: Boolean);
    procedure StartFxAction(const Fx: TD3Fx; const Index: Integer);
    procedure EndFxAction(const Fx: TD3Fx; const Index: Integer);
    procedure RemoveFx(const Index: Integer);
    procedure UpdateTrail(const P: TD3Projectile);
    procedure ExplodeParticles(const P: TD3Projectile; const HitWorld: Boolean; const Normal: TVector3);
    { a projectile's light (flying or exploding): a light volume with its
      shader's images, its color (over 1: a stronger light) }
    function NewProjectileLight(const Shader: String; const Color: TVector3;
      const Radius: Single; const PosD3: TVector3): TCastlePointLight;
    procedure SetProjectileLightColor(const L: TCastlePointLight; const Color: TVector3);
    { the flying lights follow their projectiles, explosion lights fade }
    procedure UpdateProjectileLights;
    function EntityOriginNow(const E: TD3MapEntity): TVector3;
    procedure NoteShakes(const ShaderName: String; const Position: TVector3; const Duration: Single);
    procedure UpdateShakes;
    { A sound file's amplitude every 1/60 s (like Doom 3 BFG's
      idSoundSample amplitude data): the range (highest minus lowest, 0..2
      of full scale) * 127 of the 512 samples (at 44.1 kHz; 256 of a
      22 kHz file) from that time, idSoundWorldLocal::FindAmplitude's
      window (AMPLITUDE_SAMPLES, MIXBUFFER_SAMPLES / 8); cached, empty if
      the file doesn't decode. }
    function SoundEnvelope(const Url: String): TD3Envelope;
    { lights whose shader follows their sound ("sound"): their amplitude now }
    procedure UpdateLightSounds;
    procedure SpawnScriptLight(const E: TD3MapEntity);
    procedure ApplyScriptLight(const SL: TD3ScriptLight);
    procedure SetScriptLightShader(const SL: TD3ScriptLight; const ShaderName: String);
    procedure SetScriptLightRadius(const SL: TD3ScriptLight; const Radius: Single);
    function ScriptLightEvent(const SL: TD3ScriptLight; const N: String; const Args: TD3ValueArray;
      var EventResult: TD3Value): Boolean;
    procedure UpdateScriptLights;
    procedure SpawnLightSound(const E: TD3MapEntity);
    { idLight::Event_SetSoundHandles: a light with a sound that plays gives it
      to the lights it targets (a lamp's model with its buzz and the light of
      the room: admin's office) }
    procedure LinkLightSounds;
    { Where light sound K starts: now, or for a looping sound without a
      lead-in a point within it (idSoundEmitterLocal::StartSound starts
      them at a random point, so lamps with one sound don't blink
      together); the point is the light's name's hash, the same every run
      (env CD3_SOUND_RANDOM_START=0: at its start) }
    function LightSoundStart(const K: Integer; const Leadin: Boolean): Single;
    procedure SetLightSoundEnvelope(const K: Integer; const Shader: TD3SoundShader;
      const Snd: TCastleSound);
    procedure BreakLight(const E: TD3MapEntity; const Restoring: Boolean);
    { idMover::Event_PartBlocked: movers with "damage" crush the monsters
      they move into (delta1's reactor ring, alphalabs1's hydrocon) }
    procedure UpdateMoverCrush;
    procedure PlaceSpeaker(const S: TD3Speaker);
    function NewSoundAnchor(const Master: TCastleTransform; const Home: TVector3;
      const SoundName: String): TD3SoundAnchor;
    function SoundSourceHome(const Source: TCastleSoundSource): TVector3;
    procedure UpdateSoundAnchor(const Source: TCastleSoundSource);
    procedure OccludeSoundSource(const Source: TCastleSoundSource; const MaxDistance: Single;
      const Sound: TCastleSound = nil; const Speaker: TD3Speaker = nil);
    procedure UpdateSoundOcclusion;
    procedure SpawnMover(const B: TD3BrushEntity);
    { "locked" locks the whole team (EV_Door_Lock), "toggle" counts for a
      whole team that opens by touch (idDoor::Event_SpawnDoorTrigger) }
    procedure JoinDoorTeams;
    procedure SpawnElevator(const B: TD3BrushEntity);
    function DoorMover(const Name: String): TD3Mover;
    function DoorRequirementMet(const Door: TD3Mover): Boolean;
    procedure ElevatorGotoFloor(const El: TD3Elevator; const Floor: Integer);
    procedure ElevatorDoors(const El: TD3Elevator; const Open, Enable, Close, Disable: Boolean);
    procedure ElevatorGuiState(const El: TD3Elevator; const Key, Value: String);
    procedure UpdateElevators;
    procedure SpawnSpeaker(const E: TD3MapEntity);
    procedure SpawnTrigger(const E: TD3MapEntity);
    function SpawnMonster(const ME: TD3ModelEntity): TD3Monster;
    procedure FireTrigger(const T: TD3Trigger);
    procedure ActivateTargetsNow(const E: TD3MapEntity);
    procedure Unsupported(const What: String);
    procedure UpdateTriggers(const AFeet: TVector3);
    function PlayerFaces(const T: TD3Trigger): Boolean;
    { idTrigger_Touch::TouchEntities: every entity in an enabled
      trigger_touch fires its targets and runs its "call" function with
      that entity (alphalabs3's crane chute removes what falls in) }
    procedure UpdateTouchTriggers(const Feet: TVector3);
    procedure UpdateFlashlightTriggers(const Eye: TVector3);
    procedure SpawnBindings;
    procedure SpreadLocations;
    procedure SpawnCombatNode(const E: TD3MapEntity);
    function SpawnMoveable(const B: TD3BrushEntity): TD3Moveable;
    procedure SpawnItem(const E: TD3MapEntity);
    procedure UpdateItems;
    procedure InitInventory;
    function SpawnWeapon(const Slot: Integer): TD3Weapon;
    procedure UpdateWeapon(const SecondsPassed: Single);
    function FlashlightWeaponSlot(const Slot: Integer): Boolean;
    procedure UpdateMountedFlashlight(const SecondsPassed: Single);
    procedure UpdateWeaponFlags(const W: TD3Weapon);
    procedure WeaponScriptTics(const SecondsPassed: Single);
    procedure UpdateGuiFocus;
    function GuiWithinReach: Boolean;
    { idPlayer::UpdateFocus for characters: one ready to talk in front of
      the view (FTalkFocus); its Weapon_NPC: the attack button talks }
    procedure UpdateTalkFocus;
    function TalkCandidate(const Origin, Dir: TVector3; const MaxDistance: Single): TD3Actor;
    procedure TalkTo(const A: TD3Actor);
    procedure UpdateGuiCommands;
    procedure HandleGuiCommands(const S: TD3GuiSurface; const Cmd: String);
    procedure UpdatePlayerInfo;
    { does the entity have shader parms to fade (a brush entity's or a
      light's), and its color and alpha now }
    function HasEntityColor(const E: TD3MapEntity): Boolean;
    function EntityColor(const E: TD3MapEntity): TVector4;
    { the fade instead of the one the entity has }
    procedure AddEntityFade(const Fade: TD3EntityFade);
    { a fog light's idLight::FadeIn / FadeOut }
    procedure FadeFog(const E: TD3MapEntity; const FadeIn: Boolean; const Seconds: Single);
    procedure FadeEntityColor(const AName: String; const Color: TVector3; const Seconds: Single);
    procedure ActivateInfluence(const E: TD3MapEntity);
    function SpeakerOf(const AName: String): TD3Speaker;
    procedure SetSpeakerDemonic(const AName: String; const Demonic: Boolean);
    procedure SetGuisDemonic(const AName: String; const Demonic: Boolean);
    procedure ApplyInfluence(const Inf: TD3Influence);
    procedure StartSkipping;
    procedure UpdateSkipping;
    procedure RestoreInfluence(const Inf: TD3Influence);
    procedure UpdateInfluences;
    function ActivatePlayerInfo(const E: TD3MapEntity; const Cls: String): Boolean;
    function TargetsOf(const E: TD3MapEntity): TD3MapEntityArray;
    function BarrelPosition(const W: TD3Weapon): TVector3;
    procedure DropHeldProjectile(const W: TD3Weapon);
    { the player's speed, bob cycle and movement changes }
    procedure UpdatePlayerMotion(const SecondsPassed: Single);
    { idPlayer::CrashLand after a fall: the view's dip, falling damage }
    procedure CrashLand(const FallHeight: Single);
    procedure UpdatePowerUps;
    procedure UpdateStamina(const SecondsPassed: Single);
    procedure SpawnPlayerModel;
    procedure SpawnWorldWeapon(const W: TD3Weapon);
    procedure UpdateBrass(const SecondsPassed: Single);
    procedure UpdateBrassStep(const SecondsPassed: Single);
    procedure StartRagdoll;
    { a ragdoll for a model with this entityDef's "ragdoll" (its
      articulated figure; the skeleton when there's none), nil without
      the key or with RagdollEnabled off }
    function CreateRagdoll(const Instance: TD3Md5Instance; const RagdollName: String): TD3Ragdoll;
    { idAI::Killed: StartRagdoll with the monster's "ragdoll" }
    procedure MonsterRagdoll(const Mon: TD3Monster; const Direction: TVector3);
    function MonsterDeathModel(const Mon: TD3Monster): Boolean;
    procedure MonsterKilledTargets(const Mon: TD3Monster);
    procedure UpdateWorldWeapon;
    procedure UpdatePlayerModel(const SecondsPassed: Single);
    function PlayerBodyAnim(const Base: String; const Prefixed: Boolean): String;
    function PlayerLegsAnim: String;
    procedure UpdatePlayerTorso(const SecondsPassed: Single);
    procedure PlayerSound(const Key: String);
    { place the view model: bob, lag, idle drift, muzzle kick
      (idPlayer::CalculateViewWeaponPos, idWeapon::MuzzleRise); its flash
      surfaces and light }
    procedure PresentWeapon(const W: TD3Weapon);
    { show / hide a weapon model's flash surfaces: materials whose stage
      has "if ( time + parm4 ) ..." (parm4 = -the time of the shot) }
    procedure UpdateFlashSurfaces(const W: TD3Weapon; const Model: TD3Md5Instance);
    { the muzzle flash light at the "flash" joint of a weapon model (CGE,
      world), backed up from walls along Fwd to at least 8 away
      (idWeapon::UpdateFlashPosition) }
    function FlashPosition(const Model: TD3Md5Instance; const Fwd, Fallback: TVector3): TVector3;
    procedure UpdateWeaponView(const SecondsPassed: Single);
    procedure SetWeaponInvisible(const W: TD3Weapon; const Value: Boolean);
    function WeaponEvent(const W: TD3Weapon; const Thread: TD3ScriptThread; const N: String;
      const Args: TD3ValueArray; var EventResult: TD3Value): Boolean;
    procedure WeaponFrameCommand(const Sender: TD3Md5Instance; const Command: String);
    { idInventory::HasAmmo: shots of AmmoRequired, -1 when unlimited }
    function HasAmmo(const AmmoClass: String; const Required: Integer): Integer;
    procedure UseAmmo(const AmmoClass: String; const Amount: Integer);
    { idWeapon::Event_LaunchProjectiles }
    procedure LaunchPlayerProjectiles(const W: TD3Weapon; const Count: Integer;
      const Spread, FuseOffset, LaunchPower, DamagePower: Single);
    { idWeapon::Event_Melee: True when it hit a monster }
    function WeaponMelee(const W: TD3Weapon): Boolean;
    { the nearest living monster on the ray, closer than MaxDist (CGE) }
    function RayMonster(const Origin, Dir: TVector3; const MaxDist: Single;
      out Dist: Single): TD3Monster;
    procedure DamageMonster(const Mon: TD3Monster; const Amount: Integer); overload;
    procedure MonsterSplash(const Position: TVector3; const Damage: Integer; const Radius: Single;
      const DamageDefName: String);
    function MonsterSound(const Mon: TD3Monster; const Key: String): Boolean;
    function MonsterPain(const Mon: TD3Monster; const Damage: Integer): Boolean;
    procedure GibMonster(const Mon: TD3Monster; const Direction: TVector3; const DamageDefName: String);
    procedure UpdateBurns;
    procedure BuildDamageZones(const Mon: TD3Monster);
    function MonsterHitZone(const Mon: TD3Monster; const HitPoint, Direction: TVector3; out Scale: Single): String;
    { Where the fight bot aims at a monster: its center, or, when parts of
      it take no damage (erebus6's hunter: only its heart), the joint that
      takes the most, as a player aims at the weak spot }
    function MonsterAimPoint(const Mon: TD3Monster): TVector3;
    function SpawnGibs(const E: TD3MapEntity; const Def: TStringList; const Center, Direction: TVector3): Integer;
    { the player's view axes (Doom 3 rows: forward, left, up) }
    function PlayerViewAxis: TMatrix3;
    procedure UpdateMoveables(const SecondsPassed: Single);
    procedure UpdateMoveablesStep(const SecondsPassed: Single);
    procedure DropMoveablesToFloor;
    { moveables' spin: turn it by Rot (Doom 3 world, an axis times radians)
      about its center; settle it onto its nearest face }
    procedure ActivateMoveable(const M: TD3Moveable);
    procedure TurnMoveable(const M: TD3Moveable; const Rot: TVector3);
    procedure SettleMoveable(const M: TD3Moveable; const SecondsPassed: Single);
    function MoveableContact(const M: TD3Moveable; const Dir: TVector3): TVector3;
    function CombatNodeOf(const E: TD3MapEntity): TD3CombatNode;
    procedure UpdateBindings;
    procedure SpawnBindAnchors;
    procedure UpdateLightBindings;
    { a light riding with Master (a joint of its model when JointName isn't
      empty), from MasterStart: the master's matrix when the light was
      where the map puts it }
    procedure AddLightBinding(const Light: Integer; const MasterName, JointName: String;
      const Oriented: Boolean; const MasterStart: TMatrix4; const UseMasterStart: Boolean);
    function LightMasterMatrix(const I: Integer): TMatrix4;
    { the claw of an idAFEntity_ClawFourFingers model entity (-1: not one) }
    function ClawIndex(const Model: TD3ModelEntity): Integer;
    procedure SetClawFingers(const Claw: Integer; const Angle: Single);
    procedure UpdateClaws(const SecondsPassed: Single);
    { A trigger volume's "bind" (the map's key, a script's bind event):
      it rides with Master from where the two are now; nil unbinds it
      (the volume stays). False when the entity has no trigger volume. }
    function BindTrigger(const E: TD3MapEntity; const Master: TCastleTransform;
      const Model: TD3ModelEntity = nil; const JointName: String = ''; const Oriented: Boolean = True): Boolean;
    { what a bound trigger volume rides with: the master's transformation,
      or its joint's in the map }
    function TriggerMasterMatrix(const T: TD3Trigger): TMatrix4;
    function TransformOf(const AName: String): TCastleTransform;
    function FindBinding(const Child: TCastleTransform): TD3Binding;
    procedure Bind(const Child, Parent: TCastleTransform);
    function BindingParentMatrix(const Bnd: TD3Binding): TMatrix4;
    procedure Unbind(const Child: TCastleTransform);
    procedure StartScripts;
    procedure CallScript(const FunctionName: String; const Who: String);
    function ScriptMover(const Handle: Integer): TD3ScriptMover;
    procedure ApplyScriptMover(const M: TD3ScriptMover);
    procedure UpdateScriptMovers;
    function HandleEntity(const Handle: Integer): TD3MapEntity;
    procedure SpawnActors;
    function SpawnActor(const ME: TD3ModelEntity): TD3Actor;
    function FindActor(const Handle: Integer): TD3Actor;
    function ActorChannel(const A: TD3Actor; const Channel: Single): TD3ActorChannel;
    procedure MoverWaitTics(const SecondsPassed: Single);
    function ScriptMoverBusy(const M: TD3ScriptMover): Boolean;
    procedure EnableActorChannel(const A: TD3Actor; const C: TD3ActorChannel);
    { idActor::Event_PlayAnim / PlayCycle: False (and the channel as it
      was) when the model has no such anim }
    function ActorAnim(const A: TD3Actor; const Channel: Single; const AnimName: String; const Loop: Boolean): Boolean;
    function ActorEvent(const A: TD3Actor; const Thread: TD3ScriptThread; const N: String;
      const Args: TD3ValueArray; var EventResult: TD3Value): Boolean;
    procedure UpdateActors(const SecondsPassed: Single);
    procedure ActorFrameCommand(const Sender: TD3Md5Instance; const Command: String);
    { idAnimated's frame commands (idAnimBlend::CallFrameCommands): trigger,
      sound, fx, call (enpro's tube ride explodes the tubes by them) }
    procedure AnimatedFrameCommand(const Sender: TD3Md5Instance; const Command: String);
    procedure UpdateLook(const A: TD3Actor; const SecondsPassed: Single);
    { where a monster's joint is (CGE), its chest when it has no such joint }
    function MuzzlePosition(const A: TD3Actor; const JointName: String): TVector3;
    procedure LaunchProjectile(const P: TD3Projectile; const From, Dir: TVector3);
    { idAI::TestMelee: the player within melee_range of its box }
    function ActorTestMelee(const A: TD3Actor): Boolean;
    { idAI::DirectDamage: hurt the player by the damage def; ends a
      multiframe attack }
    procedure ActorDirectDamage(const A: TD3Actor; const ADamageDefName: String);
    procedure PlayerKnockback(const Def: TStringList; const Direction: TVector3);
    { idAI::AttackMelee: hit the player in reach, True when hit }
    function ActorAttackMelee(const A: TD3Actor; const DamageDefName: String): Boolean;
    procedure UpdateProjectiles(const SecondsPassed: Single);
    { splash damage of a projectile exploding at P.Position }
    procedure SplashDamage(const P: TD3Projectile);
    { idGameLocal::RadiusDamage on the player: Damage at Position, falling
      to 0 at Radius, if nothing solid is between (rays start at Back,
      just off the surface) }
    procedure RadiusDamage(const Position, Back: TVector3; const Damage: Integer;
      const Radius: Single; const Owner: String; const SplashDefName: String = '');
    procedure ActorDamaged(const A: TD3Actor; const Killed, Pain: Boolean);
    { KnownEnemy: the player is already its enemy, so notarget doesn't hide
      it (notarget only keeps monsters from finding the player:
      idAI::ReactionTo) }
    function ActorCanSeePlayer(const A: TD3Actor; const UseFov: Boolean;
      const KnownEnemy: Boolean = False): Boolean;
    function WalkStep(const ME: TD3ModelEntity; const Mon: TD3Monster; const From, Step: TVector3;
      const Radius, Height: Single): TVector3;
    function StepTowards(const From, Step: TVector3; const Radius, Height: Single): TVector3;
    { idAI::FindPathAroundObstacles (Doom 3 world): the direction a monster
      at Feet walking along Dir (flat, unit) takes past the living monsters,
      characters and moveables in its way (Distance: how far its goal is),
      and a Step along it cut so it doesn't walk into one; Mover: the monster }
    function AvoidObstacles(const Mover: TD3Monster; const Feet, Dir: TVector3;
      const Distance, Step, SecondsPassed: Single): TVector3;
    { a flying move (no floor following): each axis of Step that isn't
      blocked; Blocked when one was. CGE coordinates, From is the feet. }
    function FlyStep(const From, Step: TVector3; const Radius, Height: Single;
      out Blocked: Boolean): TVector3;
    { idAI::FlyMove: seek the goal, bob, keep above the enemy's eyes,
      damp and approach fly_speed, collide, lean into turns }
    procedure UpdateFlying(const A: TD3Actor; const SecondsPassed: Single);
    procedure SpawnAnimated(const ME: TD3ModelEntity);
    procedure SpawnCinematicAI(const ME: TD3ModelEntity);
    procedure PlayCinematic(const A: TD3Animated);
    function FindAnimated(const E: TD3MapEntity): TD3Animated;
    procedure ActivateAnimated(const A: TD3Animated);
    procedure PlayAnimatedAnim(const A: TD3Animated; const AnimName: String);
    procedure PlayNextAnim(const A: TD3Animated);
    procedure AnimatedDone(const A: TD3Animated);
    procedure UpdateAnimated;
    procedure StartCamera(const E: TD3MapEntity);
    procedure StopCamera;
    procedure UpdateTeleportExit;
    procedure UpdateCamera;
    procedure StartFade(const Target: TVector4; const Seconds: Single);
    procedure FadeLight(const Light: Integer; const Target, Seconds: Single);
    procedure UpdateLightFades;
    function ScriptSoundSource(const Handle: Integer): TCastleSoundSource;
    function StartScriptSound(const Handle: Integer; const ShaderName: String;
      const Channel: Integer): Single;
    procedure StopScriptSound(const Handle, Channel: Integer);
    procedure ClearScriptSounds;
    function EntityHandle(const E: TD3MapEntity): Integer;
    { Doors of the same team as Door (Door itself too). }
    procedure CloseTeam(const Door: TD3Mover);
    procedure LockTeam(const Door: TD3Mover; const Value: Boolean);
    { idDoor::Event_Activate: unlocks it ("locked" 2: that's all), its
      "buddy" and itself get shaderParm7 1 (the lock lamps turn green),
      fires its targets and opens, or closes when it is open. }
    procedure ActivateDoor(const Door: TD3Mover);
    { "triggerOpened", "triggerClosed"...: the entities named by the keys
      that start with Prefix are activated. }
    procedure ActivateKeyed(const E: TD3MapEntity; const Prefix: String);
    procedure UpdateMonster(const M: TD3Monster; const SecondsPassed: Single;
      const PlayerPos: TVector3);
    procedure SetMonsterYaw(const M: TD3Monster; const YawDeg: Single);
    function CanSee(const A, B: TVector3): Boolean;
  public
    { opens Door and the doors of its team }
    procedure OpenTeam(const Door: TD3Mover);
    { A brush entity's world bounds, also while hidden or without visible
      surfaces (its model or collision model bounds); empty when none. }
    function MoverBounds(const B: TD3BrushEntity): TBox3D;
    { idSoundWorldLocal::ResolveOrigin: how far a sound at Source travels
      to the listener through the portals (a closed one adds 150), the
      straight distance in one area, MaxSingle when it can't get there }
    function SoundPathDistance(const Source, Listener: TVector3): Single; overload;
    { FirstPortal: the listener's area's portal the sound comes through
      (idSoundWorldLocal::ResolveOrigin's spatializedOrigin is on it), -1
      in the listener's area or unheard }
    function SoundPathDistance(const Source, Listener: TVector3; out FirstPortal: Integer): Single; overload;
    { Where a sound at Home plays from for the listener: Home, or through
      portals the first portal's direction at the path's distance (Path,
      MaxSingle when it can't be heard) }
    function ResolveSoundOrigin(const Home, Listener: TVector3; out FirstPortal: Integer;
      out Path: Single): TVector3;
    procedure UpdateSoundPortalDistances(const Listener: TVector3);
    { idAnimatedEntity::AddLocalDamageEffect: the wound's blood particles
      (smoke_wound_flesh) and a blood splat decal behind it (mtr_splat_flesh*);
      Direction points back along the shot }
    { idAnimatedEntity::AddDamageEffect: the hit's smoke, wound overlay and
      splats by the surface type of the mesh triangle hit (metal,
      ricochet...; an actor's default flesh). The surface type. }
    function EmitWound(const E: TD3MapEntity; const Def: TStringList; const Position, Direction: TVector3): String;
    { the surface type of E's mesh where a shot along -Direction hits it
      near Position ('' when it hits no triangle or its material has none) }
    function WoundSurfaceType(const E: TD3MapEntity; const Position, Direction: TVector3): String;
    function ItemOf(const E: TD3MapEntity): TD3Item;
    { idAI::Event_Burn: the time of death, the burn particles, the skins'
      burn-away stages alpha tested from now on }
    procedure ActorBurn(const A: TD3Actor);
    { a sound shader's sound (one of its files at random), nil when missing }
    function SoundFromShader(const ShaderName: String): TCastleSound;
    procedure PlaySoundAt(const ShaderName: String; const Position: TVector3);
    { a segment blocked for monsters (MASK_MONSTERSOLID: solid and
      monsterclip, not playerclip) }
    function MonsterSegmentCollision(const A, B: TVector3): Boolean;
  private
    { The map's children and their bounding boxes at FBroadTime (see
      MapSegmentCollision). The pointers are only compared, never used. }
    FBroadItems: array of Pointer;
    FBroadIndex: array of Integer;
    FBroadBoxes: array of TBox3D;
    FBroadCount, FBroadMapCount: Integer;
    FBroadTime: Single;
    FUpdateParts: array [0..UpdatePartCount - 1] of Single;
    procedure BroadphaseUpdate;
    procedure BuildPlayerWorld;
    { The map's child of candidate K, nil when the map's children changed
      since the boxes were taken. }
    function BroadChild(const K: Integer): TCastleTransform;
  public
    { console r_broadphase: off, the world's own collision methods }
    Broadphase: Boolean;
    { The parts of the last Update that took 5 ms or more: " actors 0.12
      scripts 0.03" (the long frame log line). }
    function UpdateParts: String;
    { The seconds of part I (0..UpdatePartCount - 1) of the last Update,
      named by UpdatePartName (console "perf"). }
    function UpdatePartTime(const I: Integer): Single;
    { Like the world's WorldSegmentCollision, but only the map's scenes
      whose bounding box the segment reaches are asked (a map has a
      thousand, and monsters ask several times each every frame). }
    function MapSegmentCollision(const A, B: TVector3): Boolean;
    { The distance from Origin straight down to what a ray cast hits (the
      world's WorldRayCast), when it is within MaxDist. }
    function MapRayDown(const Origin: TVector3; const MaxDist: Single; out Dist: Single): Boolean;
    { The same along Direction (normalized). }
    function MapRay(const Origin, Direction: TVector3; const MaxDist: Single; out Dist: Single): Boolean;
    { The nearest hit of the ray among the scenes within MaxDist of its
      start (nil: none; the caller frees it). }
    function MapRayCollision(const Origin, Direction: TVector3; const MaxDist: Single): TRayCollision;
    function CollisionBenchmark(const Eye: TVector3): String;
    { idEntity::BindToJoint: Child follows Model's joint (Oriented: its
      rotation too). False without such a joint. }
    function BindToJoint(const Child: TCastleTransform; const Model: TD3ModelEntity;
      const JointName: String; const Oriented: Boolean): Boolean;
  public
    { Player state }
    Health, Armor: Integer;
    God, NoTarget: Boolean;
    { monsters out of the player's PVS stop thinking (console g_dormant) }
    DormancyEnabled: Boolean;
    { Doom 3's dormancy rule (idEntity::DoDormantTests): a monster whose
      area isn't connected to the player's through open portals
      (idRenderWorld::AreasAreConnected) is dormant 3 s after it was cut
      off; a connected one is dormant only until it was once in the
      player's PVS, then it stays awake. Env CD3_DORMANT_CONNECTED=0: the
      PVS alone (dormant 3 s after it left the PVS), the old rule }
    DormantConnected: Boolean;
    { idPlayer::EnterCinematic hides the player, and idAI::ReactionTo
      ignores hidden actors: during a cinematic no monster finds the
      player (one already after it keeps it); idGameLocal::SetCamera also
      removes the active monsters after the player that aren't in the
      cinematic. Env CD3_CINEMATIC_HIDES_PLAYER=0: neither. }
    MeleeKickDir: Boolean;
    MissingAnimKeeps: Boolean;
    { a torso action (playAnim on ANIMCHANNEL_TORSO: pain, attacks) while
      the legs walk plays on the model's torso joints, the legs walking on
      (idAnimator's channels; env CD3_TORSO_CHANNEL=0: the whole body
      plays the action) }
    TorsoChannels: Boolean;
    SpawnThinkFrames: Integer;
    { overrideAnim done like Doom 3's (env CD3_OVERRIDE_ANIM=0: ignored) }
    OverrideAnims: Boolean;
    { MoverWaitTics (env CD3_MOVER_TICS=0: off) }
    MoverTics: Boolean;
    { the map's sys.waitFrame threads get a turn per 1/60 s tic too, and
      rotate starts at the tic (env CD3_FRAME_TICS=0: once a frame) }
    FrameTics: Boolean;
    { walking actors land on the floor (env CD3_ACTOR_LANDS=0 off) }
    ActorLands: Boolean;
    CinematicHidesPlayer: Boolean;
    { monsters and scripted AI dormant now }
    property DormantCount: Integer read FDormantCount;
  public
    Kills: Integer;
    { Seconds since the last pistol shot (for the muzzle flash) }
    SinceFire: Single;
    { Entities activated since the map was spawned (statistics, tests). }
    ActivationCount: Integer;
    { Projectiles launched since the map was spawned (statistics, tests). }
    ProjectilesLaunched: Integer;
    { Script threads and the entities they move stand still (g_stopTime). }
    ScriptsPaused: Boolean;
    { the game time the particles show while ScriptsPaused (g_stopTime;
      -1: not paused) }
    ParticlePauseTime: Single;
    { the inventory (idInventory): max health / armor of the player def,
      weapons by slot (def_weaponN) and each one's clip (-1: full when
      first used) }
    MaxHealth, MaxArmor: Integer;
    WeaponBits: Cardinal;
    WeaponDefs: array [0..31] of String;
    Clip: array [0..31] of Integer;
    { The player's view direction (CGE), set by the view each frame: weapons
      aim and their view models turn with it. }
    PlayerViewDir: TVector3;
    { pm_bob: the view bobs (the view model always does) }
    ViewBobEnabled: Boolean;
    { set by the view each frame: the player is jumping (going up), or
      flying (noclip: no steps, no falls) }
    PlayerJumping, PlayerFlying: Boolean;
    { the feet are on a slope (TViewPlay.UpdatePlayerMomentum): going down
      it is no fall }
    PlayerOnSlope: Boolean;
    { PlayerPhysics moves the player: its steps and landings instead of
      guesses from the eye's moves }
    PlayerByPhysics: Boolean;
    { climbing a ladder (TViewPlay.UpdateLadder): no falls, no step ups }
    PlayerOnLadder: Boolean;
    { a flying (noclip) player touches trigger volumes: off like Doom 3's
      (idPlayer::Think calls TouchTriggers only without noclip), on for the
      route playthroughs, which fly through the triggers on the way
      (console route, fight; g_noclipTriggers) }
    NoclipTouchesTriggers: Boolean;
    { set by the view each frame: the run key is held, the player moves
      (forward / sideways keys) }
    PlayerRunning, PlayerMoving: Boolean;
    { pm_thirdPerson: the view is behind the player, whose body shows }
    ThirdPerson: Boolean;
    { The menu's player options (Doom 3's user info): ui_showGun shows the
      weapon's view model, ui_autoReload makes the weapon scripts reload
      an empty clip on their own (their autoReload event), ui_autoSwitch
      raises a weapon when it is picked up for the first time.
      All on by default, like Doom 3. }
    ShowGun, AutoReload, AutoSwitch: Boolean;
    { pm_thirdPersonDeath: dead, the view backs away from the body }
    ThirdPersonDeath: Boolean;
    { set by the view each frame: the crouch key is held }
    PlayerCrouchHeld: Boolean;
    { the dead body falls as a ragdoll when the player def has "ragdoll"
      (console ragdoll), else it plays its death anim }
    RagdollEnabled: Boolean;
    { brass is ejected (g_showBrass) }
    ShowBrass: Boolean;
    { pm_thirdPersonRange, pm_thirdPersonHeight, pm_thirdPersonAngle,
      pm_thirdPersonClip }
    ThirdPersonRange, ThirdPersonHeight, ThirdPersonAngle: Single;
    ThirdPersonClip: Boolean;
    { pm_stamina (seconds of running, 0: no stamina), pm_staminarate,
      pm_staminathreshold }
    StaminaMax, StaminaRate, StaminaThreshold: Single;
    { the last landing's delta (Doom 3: speed squared / 10000), for tests }
    LastFallDelta: Single;
    { the player def's sound key last played (snd_pain_small...), for tests }
    LastPlayerSound: String;
    { The attack button is held (idPlayer: WEAPON_ATTACK). }
    Attack: Boolean;
    constructor Create(const AMap: TDoom3Map);
    destructor Destroy; override;
    { Create movers, monsters, speakers for the loaded map. }
    procedure Spawn;
    { After Spawn on a map started fresh (not a restored save):
      idPlayer::Spawn fires the "devmap" entity's targets when the map came
      from the console's map command (DevMap), not from the level before or
      a new game: the level's play testing weapons; and
      idPlayer::SelectInitialSpawnPoint the spawn spot's targets, a frame
      later (objectives, relays). }
    procedure StartSpawnSpot(const DevMap: Boolean);
    procedure Clear;
    { sys.setShaderParm: Doom 3's global shader parameter Index (0..7,
      global0..7 of every material; D3ShaderGlobals) }
    procedure SetShaderGlobal(const Index: Integer; const Value: Single);
    { the globals as text ("global0 1 ...") }
    function ShaderGlobalsText: String;
    { After Spawn (and a restored game), before the load prepares the map:
      a hidden view model of each weapon the player has or the map's items
      give, kept until Clear, so the load prepares their textures (a
      weapon's first raise evaluated the arms' and its normal maps, up to
      0.3 s; Doom 3 precaches them too). }
    procedure PrepareWeaponViews;
    { their parent (nil before PrepareWeaponViews or without them): the
      load keeps their decoded images, so a weapon's own view model finds
      them in CGE's image cache instead of reading them again }
    { the weapon a pickup or a script asked to raise, until it is raised }
    property PendingWeaponSelect: String read FSelectWeaponName;
    property PreparedViewsHolder: TCastleTransform read FPreparedViewsHolder;
    { Per frame. PlayerEye is the camera position. }
    procedure Update(const SecondsPassed: Single; const PlayerEye: TVector3);
    { Fire the pistol. True if a shot was fired. }
    function Fire(const Origin, Dir: TVector3): Boolean;
    { Use: open a door in front of the player, or talk to a character
      (idAI::TalkTo) there. }
    procedure Use(const Origin, Dir: TVector3);
    procedure DamagePlayer(const Amount: Integer); overload;
    { idPlayer::Damage with a damage def (its kick_time, kick_amplitude,
      blob_*, mtr_blob) and the direction of the force (CGE, from the
      attacker; zero: none): the view kicks, blobs and the tunnel vision
      show, the player cries out (pain_delay apart) }
    procedure DamagePlayer(const Amount: Integer; const DamageDefName: String;
      const Direction: TVector3); overload;
    { Doom 3's falling speed (gravity 1066) after Seconds of falling, at
      least FallSpeedMin (stepping down stays quick) }
    class function FallSpeed(const Seconds: Single): Single; static;
    { What armor saves of a hit to the player (idPlayer::CalcDamagePoints). }
    class function ArmorSaves(const Amount, ArmorLeft: Integer; const NoArmor: Boolean): Integer; static;
    { The screen blobs still showing (idPlayerView's screenBlobs). }
    function ScreenBlobs: specialize TArray<TD3ScreenBlob>;
    { Seconds since the player was last hurt (large when never). }
    function SinceDamage: Single;
    { idPlayerView::DoubleVision's shift (0..0.5 of the screen's width; 0:
      no double vision) }
    function DoubleVisionShift: Single;
    { Resurrection of Evil's bloom (FullscreenFX_Bloom): on, and the
      intensity it goes to (each of its 30 copies of the frame is scaled
      by 1 + n * intensity about the center) }
    property BloomEnabled: Boolean read FBloomEnabled write FBloomEnabled;
    property BloomIntensity: Single read FBloomIntensity write FBloomIntensity;
    { The armor's screen effect (armorViewEffect) after armor took a hit:
      1 fading to 0 in 0.25 s }
    function ArmorPulse: Single;
    { The knockback's move for this frame (CGE), its velocity slowed by
      Doom 3's ground friction; the view moves the camera by it. }
    function KnockbackMove(const SecondsPassed: Single): TVector3;
    property KnockbackVelocity: TVector3 read FKnockVel;
    { The knockback since the last call, for PlayerPhysics: it takes over
      from KnockbackMove. }
    function TakeKnockback(out Velocity: TVector3; out Time: Single; out Replace: Boolean): Boolean;
    { Doom 3's player physics (idPhysics_Player), moved by the view. }
    property PlayerPhysics: TD3PlayerPhysics read FPlayerPhysics;
    { The triangles around the player for it (Doom 3 coordinates). }
    procedure GatherPlayerClip(const Soup: TD3ClipSoup; const Region: TBox3D);
    { The same for a monster: its clip polygons, no moveables and bodies. }
    procedure GatherClip(const Soup: TD3ClipSoup; const Region: TBox3D; const ForMonster: Boolean);
    { A monster (Mon) or character (Mon nil) stands in the player's way
      (CONTENTS_BODY: alive, shown, solid), and he in its. }
    function BodyBlocks(const ME: TD3ModelEntity; const Mon: TD3Monster): Boolean;
    { Its box around its origin (Doom 3 axes); False without one. }
    function BodyBox(const ME: TD3ModelEntity; const Mon: TD3Monster; out Lo, Hi: TVector3;
      const ForMoves: Boolean = False): Boolean;
    { A monster's step as a box of its own size (Doom 3 world; False: it has
      none): WalkStep and FlyStep's. }
    function MonsterStep(const ME: TD3ModelEntity; const Mon: TD3Monster; const From, Delta: TVector3;
      const Fly: Boolean; out NewPos: TVector3; out Blocked: Boolean): Boolean;
    { A walk from Feet to Goal (Doom 3 world) that a monster or character
      stands in: the shortest way around its box (from Feet to Goal), its
      name; False when none is in the way or both sides are shut. }
    function BodyDetour(const Feet, Goal: TVector3; out Way: TD3PointArray; out Who: String): Boolean;
    { A player standing at P (Doom 3 world) would be in a monster or character. }
    function BodyAt(const P: TVector3; const Margin: Single): Boolean;
    { Its box touches the player's. }
    function BodyInPlayer(const ME: TD3ModelEntity; const Mon: TD3Monster): Boolean;
    { Its move From .. NewPos (Doom 3 world) as far as the player lets it,
      then along his side; Around: past him, on its way to Goal. }
    function KeepOffPlayer(const ME: TD3ModelEntity; const Mon: TD3Monster;
      const From, NewPos: TVector3; const Around: Boolean; const Goal: TVector3): TVector3;
    { the knockback threw the player up (the view turns its gravity off
      until it lands, at the height it took off from) }
    property KnockbackAirborne: Boolean read FKnockAir;
    { the highest the last knockback threw the player (units) }
    property KnockbackPeak: Single read FKnockPeak;
    { the view couldn't move the camera by the knockback's move: it hit a
      ceiling (it falls), or landed on something }
    procedure KnockbackBlocked;
    { stamina: seconds of running left (StaminaMax when full) }
    property Stamina: Single read FStamina write FStamina;
    { idPlayer::AdjustSpeed's bobFrac: 1 runs at full speed, 0 walks }
    property RunFraction: Single read FRunFraction;
    { The player's body (nil without a player def "model"); its holder
      exists in third person. }
    property PlayerModel: TD3Md5Instance read FPlayerModel;
    property PlayerModelHolder: TCastleTransform read FPlayerHolder;
    { The skin the body should wear: the def's "skin", its "_berserk"
      skin under berserk, "skin_invisibility" when invisible (idPlayer's
      powerUpSkin). }
    function PlayerSkinName: String;
    { idPlayer::OffsetThirdPersonView: the camera (CGE) behind the eye,
      for the view's angles (Doom 3 pitch, yaw, roll), clipped by walls;
      Angles comes back looking at the focus point. With pm_thirdPerson
      its cvars, dead with pm_thirdPersonDeath backing away from 20 to 140
      in 3 s (idPlayer::CalculateRenderView). }
    procedure ThirdPersonView(const Eye: TVector3; var Angles: TVector3; out ViewPos: TVector3);
    procedure ThirdPersonViewAt(const Eye: TVector3; var Angles: TVector3; const AAngle, ARange,
      AHeight: Single; const AClip: Boolean; out ViewPos: TVector3);
    { the view is a third person one (pm_thirdPerson, or dead with
      pm_thirdPersonDeath) }
    function ThirdPersonActive: Boolean;
    { Crouching: the crouch key held makes the player crouch; standing up
      waits for room above (pm_normalheight). The eye eases to its height
      (pm_crouchviewheight 32, pm_normalviewheight 68, pm_deadviewheight 10
      when dead) by pm_crouchrate 0.87 a 60 Hz frame. Eye is the camera; the
      view moves it by the change of EyeHeight. }
    procedure UpdateCrouch(const SecondsPassed: Single; const Eye: TVector3);
    property Crouched: Boolean read FCrouched;
    property EyeHeight: Single read FEyeHeight;
    { room above the crouched player to stand up }
    function CanStandUp(const Eye: TVector3): Boolean;
    { the player's feet (CGE): the eye minus EyeHeight }
    function PlayerFeet: TVector3;
    { The player was put somewhere else (a teleport, the console): not a
      move nor a fall. Eye: the new eye position (CGE world). }
    procedure PlayerTeleported(const Eye: TVector3);
    { the player's box height: pm_normalheight 74, pm_crouchheight 38,
      pm_deadheight 20 }
    function PlayerBodyHeight: Single;
    { walking speed's multiplier for the crouched speed (pm_crouchspeed 80
      over pm_walkspeed 140), 1 standing }
    function CrouchSpeedScale: Single;
    { idWeapon::Event_EjectBrass: a casing of the weapon's def_ejectBrass
      from its "eject" joint (the world model's in third person, else the
      view model's), flying 40 along the view's forward + left + up. False
      without brass or joint. }
    function EjectBrass(const W: TD3Weapon): Boolean;
    { brass and debris (gibs) flying around }
    property Brass: specialize TObjectList<TD3Brass> read FBrass;
    { A casing or gib of the entity def Def flying from Position (CGE);
      Fuse 0: the def's "fuse". Nil without a static model. }
    function SpawnDebris(const Def: TStringList; const Position, Velocity, AngularVelocity: TVector3;
      const Yaw, Fuse: Single): TD3Brass;
    { A damage def's values (damage_* entityDef): Found false when missing
      (the Damage is then Default). }
    function DamageInfo(const DefName: String; const DefaultDamage: Integer = 10): TD3DamageInfo;
    { Hurt a monster with a damage def; Direction (CGE) is the force's
      direction (zero: none): the ragdoll is pushed along it. }
    procedure DamageMonster(const Mon: TD3Monster; const Amount: Integer; const DamageDefName: String;
      const Direction: TVector3); overload;
    { DamageMonster hit at HitPoint (CGE world): the damage group of the
      joint nearest it scales the damage and picks the pain anim }
    procedure DamageMonsterAt(const Mon: TD3Monster; const Amount: Integer; const DamageDefName: String;
      const Direction, HitPoint: TVector3; const HasHitPoint: Boolean);
    { The dead player was gibbed (its body shows no more). }
    property PlayerGibbed: Boolean read FPlayerGibbed;
    { the dead body's ragdoll, nil when it isn't one }
    property PlayerRagdoll: TD3Ragdoll read FRagdoll;
    { the world along a segment: whether it hits within MaxDist, how far
      and the surface's normal (facing back along Dir) }
    function WorldHit(const From, Dir: TVector3; const MaxDist: Single;
      out Distance: Single; out N: TVector3): Boolean;
    { the stamina in percent (the HUD's player_stamina), -1 without }
    function StaminaPercent: Integer;
    { stamina is off: pm_stamina 0 or worldspawn's no_stamina }
    function StaminaDisabled: Boolean;
    { pm_walkspeed, pm_runspeed blended by RunFraction, over walking: the
      run key's speed multiplier }
    function RunMultiplier: Single;
    { idPlayer::GivePowerUp: Powerup (PowerupBerserk...) for Seconds (0:
      the "time" of its powerup_<name> def). Berserk switches to the
      fists, megahealth sets the health; each plays its player sound. }
    function GivePowerUp(const Powerup: Integer; const Seconds: Single): Boolean;
    function PowerUpActive(const Powerup: Integer): Boolean;
    { seconds left (0 when off) }
    function PowerUpLeft(const Powerup: Integer): Single;
    procedure ClearPowerUps;
    { idPlayer::PowerUpModifier( SPEED ): 1.7 with berserk }
    function SpeedModifier: Single;
    { a monster hurts the player: nothing while berserk (idPlayer::Damage
      ignores AI attackers then) }
    procedure DamagePlayerByMonster(const Amount: Integer; const DamageDefName: String;
      const Direction: TVector3);

    function PlayerDead: Boolean;
    { the air left in percent (the HUD's player_air), and in a vacuum now }
    function AirPercent: Integer;
    property Airless: Boolean read FAirless;
    { idPlayer::UpdatePowerupHud (Resurrection of Evil): the envirosuit's
      air time (the powerup ENVIROTIME) as a bar of 60 s, in percent (-1:
      no powerup to show), and the seconds left }
    function HudPowerupPercent: Integer;
    function HudPowerupSeconds: Integer;
    { the envirosuit is on (the powerup ENVIROSUIT: its head light) }
    function EnviroSuitOn: Boolean;
    { idPlayer::ClearPowerup }
    procedure ClearPowerUp(const Powerup: Integer);
    { the clearance the last target_givesecurity gave }
    property Security: String read FSecurity;
    { "noAir" / "Air" once when the player enters / leaves a vacuum (the
      HUD's named events), else '' }
    function TakeAirEvent: String;
    { 0.25 during d3xp's hell time: monsters, projectiles, movers and
      animations run slower, the player doesn't }
    function WorldTimeScale: Single;
    function MiscScriptEvent(const Thread: TD3ScriptThread; const Target: Integer; const N: String;
      const Args: TD3ValueArray; var EventResult: TD3Value): Boolean;
    { Fire the targets of E after Delay seconds (idEntity::ActivateTargets). }
    procedure ActivateTargets(const E: TD3MapEntity; const Delay: Single = 0);
    { Activate one entity (its Event_Activate), as if a trigger targeted it. }
    procedure Activate(const E: TD3MapEntity);
    { idTrigger_Multi::Event_Trigger for a trigger without a volume (a
      trigger_relay; DefaultWait: its class's "wait"): the first activation
      of a "triggerFirst" one only arms it; no firing before its "wait"
      (+- "random") is over; "wait" -1 fires once (Doom 3 removes it).
      mc_underground's invasion door opens again and again, its relay
      (wait -1) started the invasion cameras each time. }
    procedure RelayActivated(const E: TD3MapEntity; const DefaultWait: Single);
    { The map entity with this name, nil if none. }
    function FindEntity(const AName: String): TD3MapEntity;
    { Whether the entity of this name was removed (its census state). }
    function EntityRemoved(const AName: String): Boolean;
    { The light a script spawned with this name, nil when none. }
    function ScriptLightOf(const AName: String): TD3ScriptLight;
    { For TD3GameScriptHost: scripts' entity handles and events. }
    function ScriptFindEntity(const AName: String): Integer;
    function ScriptEntityName(const Handle: Integer): String;
    function ScriptEntityBusy(const Handle: Integer): Boolean;
    function ScriptSwitchState(const T: TD3ScriptThread): Boolean;
    function ScriptEvent(const Thread: TD3ScriptThread; const Target: Integer; const Event: TD3ScriptEvent;
      const Args: TD3ValueArray; var EventResult: TD3Value): Boolean;
    function ScriptEntityObject(const Handle: Integer): TD3ScriptObject;
    { One line: script threads, moving entities. }
    function ScriptStatus: String;
    { One line per actor: state, legs state, animation, position. }
    function ActorStatus: String;
    { Every map entity and script spawned one, a line each: name, class,
      state (alive, spawned, removed, picked, carried, inhibited, spawnfunc, nodef,
      dead)
      and, for
      actors, the script state and health, tab separated, to compare with
      dhewm3's listEntities / listMonsters (tools/map_census.py). }
    function EntityCensus: TStringList;
    { Remove (hide) an entity for good (func_remove, a script's remove()),
      and what is bound to it (idEntity::RemoveBinds). }
    procedure RemoveEntity(const E: TD3MapEntity);
    { A cinematic camera (idCameraAnim, idCameraView) sets the view. }
    function CinematicActive: Boolean;
    { the player can't be found by monsters now (notarget, a cinematic) }
    function PlayerHiddenFromAI: Boolean;
    procedure RemoveCinematicEnemies(const Camera: TD3MapEntity);
    { The cinematic camera's view in CGE coordinates, its horizontal field
      of view in degrees. }
    procedure CinematicView(out Position, Direction, Up: TVector3; out FovDeg: Single);
    { Skip the cinematic, like Escape in Doom 3: the game runs (Skipping)
      until its cameras are done, with the sound muted. }
    procedure SkipCinematic;
    { A skipped cinematic still runs: step the game (1/60 s at a time,
      without drawing) until this is false. }
    property Skipping: Boolean read FSkipping;
    { the last skip ran its 600 s of game time out with the camera still on:
      a camera that never ends (Resurrection of Evil's credits after hell) }
    property SkipRanOut: Boolean read FSkipRanOut;
    { Color over the screen (alpha 0: nothing), from trigger_fade and the
      scripts' fades. }
    function FadeColor: TVector4;
    { info_player_teleport asked to move the player: where (feet). }
    function TakeTeleport(out FeetPos: TVector3; out YawDeg: Single): Boolean;
    { The name of the playing cinematic camera entity, '' if none. }
    function CinematicName: String;
    { The compiled scripts of the map (nil: none, or they don't compile). }
    property Script: TD3ScriptVM read FScript;
    { Seconds the player has been dead. }
    property DeadTime: Single read FDeadTime;
    property Movers: specialize TObjectList<TD3Mover> read FMovers;
    property Elevators: specialize TObjectList<TD3Elevator> read FElevators;
    { idElevator::HandleSingleGuiCommand "changefloor N" }
    procedure ElevatorChangeFloor(const El: TD3Elevator; const Floor: Integer);
    function ElevatorOf(const E: TD3MapEntity): TD3Elevator;
    property Monsters: specialize TObjectList<TD3Monster> read FMonsters;
    property Triggers: specialize TObjectList<TD3Trigger> read FTriggers;
    property Animated: specialize TObjectList<TD3Animated> read FAnimated;
    property Actors: specialize TObjectList<TD3Actor> read FActors;
    property Projectiles: specialize TObjectList<TD3Projectile> read FProjectiles;
    { projectiles' explosion lights still fading }
    property FadingLights: specialize TObjectList<TD3FadingLight> read FFadingLights;
    { Start an FX decl (fx/*.fx) at a Doom 3 origin and axis, for an
      entity (nil: none); nil when the decl is missing. }
    function StartFx(const DeclName: String; const Origin: TVector3; const Axis: TD3Axis;
      const E: TD3MapEntity): TD3Fx;
    { A one-shot particle system (Doom 3's smoke) at a CGE position,
      facing a Doom 3 axis. }
    function EmitSmoke(const DeclName, Who: String; const Position: TVector3;
      const Axis: TD3Axis): TD3ParticleEmitter;
    property Emitters: specialize TObjectList<TD3ParticleEmitter> read FEmitters;
    property EmitterEntities: specialize TObjectList<TD3EmitterEntity> read FEmitterEntities;
    property Fx: specialize TObjectList<TD3Fx> read FFx;
    { Decals on the world (projectile hits, FX decal actions). }
    property Decals: TD3DecalSystem read FDecals;
    { The interactive GUI the player's view is on (within
      GuiFocusDistance): the cursor shows on it, the attack button clicks,
      the weapon is lowered. }
    property GuiFocus: TD3GuiSurface read FGuiFocus;
    { the character the attack button talks to ('nil': none) }
    property TalkFocus: TD3Actor read FTalkFocus;
    property GuiClicks: Integer read FGuiClicks;

    { Player information (roadmap 5f). PDAs carried (pda decl names; the
      "personal" one from the start), emails given to the personal PDA
      (target_giveemail), videos (item_videocd). }
    property Pdas: TStringList read FPdas;
    property Emails: TStringList read FEmails;
    property Videos: TStringList read FVideos;
    procedure GivePDA(const AName: String; const Quiet: Boolean = False);
    procedure GiveEmail(const AName: String);
    procedure GiveVideo(const AName: String);
    { Objectives (item_objective / item_objectivecomplete) and the mission
      objective (target_primaryobjective). }
    function ObjectiveCount: Integer;
    { idPlayer's "playpdaaudio": the audio log of a PDA (its list row:
      0 the personal one, else newest first) }
    { the PDA's sound channel (audio logs, the videos' sound) }
    procedure PlayPdaSound(const ShaderName: String);
    procedure StopPdaSound;
    procedure PlayPdaAudio(const OtherPda: Boolean; const PdaRow, AudioIndex: Integer);
    function Objective(const I: Integer): TD3Objective;
    property MissionObjective: String read FMissionObjective;
    procedure GiveObjective(const Title, Text, Screenshot: String);
    procedure AddObjectiveRemoval(const E: TD3MapEntity);
    procedure CompleteObjective(const Title, Text: String);
    { The notice on the HUD: 'New Objective' / 'Objective Complete' with
      its title and text, until the player walks 64 units (2 s later). }
    property ObjectiveNotice: String read FObjectiveNotice;
    property ObjectiveNoticeTitle: String read FObjectiveNoticeTitle;
    property ObjectiveNoticeText: String read FObjectiveNoticeText;
    { A tip (target_tip, idPlayer::ShowTip) until the player walks 96 units. }
    property TipTitle: String read FTipTitle;
    property TipText: String read FTipText;
    procedure ShowTip(const Title, Tip: String);
    procedure HideTip;
    { func_radiochatter playing (the HUD's radio indicator) }
    function RadioChatter: Boolean;
    { Give an item entityDef (target_give): its inv_ keys, powerup or PDA. }
    function GiveItemDef(const DefName: String): Boolean;
    { The view's field of view set by target_setfov (degrees; 0: the
      default). }
    function ViewFov: Single;
    function EntityFadeCount: Integer;
    { target_endlevel: the next map it named ('' until then). }
    property EndLevelMap: String read FEndLevelMap;
    property WeaponsDisabled: Boolean read FWeaponsDisabled write FWeaponsDisabled;
    { target_setinfluence's influenceLevel (0: none) }
    property InfluenceLevel: Integer read FInfluenceLevel;
    { target_setinfluence's vision material over the view ('': none) and its
      strength (idPlayerView::InfluenceVision) }
    property InfluenceMaterial: String read FInfluenceMaterial;
    function InfluenceAlpha: Single;
    { idPlayer::RemoveWeapon: the weapon (by def name) leaves the inventory }
    procedure RemoveWeapon(const WeaponName: String);
    { the weapon's flashlight event (weapon scripts) }
    property OnFlashlight: TD3BoolEvent read FOnFlashlight write FOnFlashlight;
    { Doom 3 BFG's armor mounted flashlight instead of the flashlight weapon
      (the weapon isn't picked up or selected): set by Clear on BFG data }
    property MountedFlashlight: Boolean read FMountedFlashlight write FMountedFlashlight;
    { idPlayer's IMPULSE_16: off, or on when allowed (alive, weapons
      enabled, no cinematic, a quarter of the battery); the new state }
    function ToggleMountedFlashlight: Boolean;
    { the mounted flashlight lights this frame (on, no cinematic, no flicker) }
    function MountedFlashlightLit: Boolean;
    property MountedFlashlightOn: Boolean read FMountedLightOn;
    { the battery, 0..1 }
    function FlashlightBattery: Single;
    { weapon_flashlight's global_flashlight_intensity (alphalabs2's plasma
      discharges dim it): 1 without the script global }
    function FlashlightIntensity: Single;
    property OnEndLevel: TD3MessageEvent read FOnEndLevel write FOnEndLevel;
    { Doom 3 BFG's target_checkpoint (the entity's name): an autosave }
    property OnCheckpoint: TD3MessageEvent read FOnCheckpoint write FOnCheckpoint;
    { The view's flashlight this frame (any kind: the weapon, the mounted
      one, the plain light), lit and its direction (CGE): its beam touches
      flashlight triggers (idWeapon::AlertMonsters' trace). }
    procedure SetFlashlightBeam(const Lit: Boolean; const Dir: TVector3);
    { Did the trigger of this entity name fire (at least once)? }
    function TriggerFired(const AName: String): Boolean;
    { The shader parameters of an entity's brush entity, static model or
      md5 model (nil: none), and one set (an md5 model's head too). }
    function EntityParms(const E: TD3MapEntity): TD3EntityParms;
    procedure SetEntityParm(const E: TD3MapEntity; const Index: Integer; const Value: Single);
    { d3xp's active info_portalsky (idGameLocal::portalSkyEnt): the one
      without "triggered" at the start, the last one activated after; nil
      when the map has none }
    property PortalSky: TD3MapEntity read FPortalSky;
    { A god mode route run (TViewPlay.WalkRoute, not fighting): damage that
      passes god mode ("noGod": pits, lava kill triggers) is ignored too,
      logged once per damage def; the route places the player along its
      path, which may cross such a volume where Doom 3's player would ride
      a platform (Doom 3 BFG's hell1). }
    property RouteInvulnerable: Boolean read FRouteInvulnerable write FRouteInvulnerable;
    { Stick a decal at a Doom 3 point with a surface normal (console
      decal, projectiles); the decal scene joins the map on the first. }
    procedure AddDecal(const MaterialName: String; const Position, Normal: TVector3;
      const Size: Single);
    property Aas: TD3AasFile read FAas;
    property CombatNodes: specialize TObjectList<TD3CombatNode> read FCombatNodes;
    property Moveables: specialize TObjectList<TD3Moveable> read FMoveables;
    property Items: specialize TObjectList<TD3Item> read FItems;
    { inventory (idInventory, idPlayer::Give) }
    { the player's entityDef: player_doommarine, else the test level's
      player_test (nil without one) }
    property PlayerDef: TStringList read FPlayerDef;
    { idPlayer::Give / idInventory::Give: one stat ("health", "armor",
      "ammo_bullets", "weapon", "inclip_<ammo>", "item"...); False when it
      took nothing (full) }
    function Give(const Stat, Value: String): Boolean;
    { an item's pickup (idItem::Pickup): True when the player took it }
    function PickupItem(const Item: TD3Item): Boolean;
    { Picks up the weapons placed within Radius of Feet (Doom 3
      coordinates) that aren't hidden or waiting for a trigger: the loadout
      id put by the start of maps a player reaches with every weapon
      (cpuboss: a closet 800 units from the start), for fight runs that
      start a map alone. Returns how many. }
    function PickUpStartKit(const Feet: TVector3; const Radius: Single): Integer;
    function AmmoCount(const AmmoClass: String): Integer;
    procedure SetAmmo(const AmmoClass: String; const Count: Integer);
    { max_<ammo class> of the player def (0: none can be carried) }
    function MaxAmmo(const AmmoClass: String): Integer;
    { the slot of a weapon entityDef name (def_weaponN), -1 if none }
    function WeaponSlot(const WeaponName: String): Integer;
    function HasWeapon(const Slot: Integer): Boolean;
    { carried items (inv_carry: keys, PDAs) by inv_name }
    property Carried: TStringList read FCarried;
    { inventory as text, for the console }
    function InventoryStatus: String;
    { The fighting playthrough (console "fight"): the nearest monster that
      is alive, shown, after the player and in sight of Eye (CGE), within
      MaxDist; its center and name. Names in Ignore (comma separated) are
      left out. }
    function FightTarget(const Eye: TVector3; const MaxDist: Single; const Ignore: String;
      out Target: TVector3; out TargetName: String; const Hunted: String = ''): Boolean;
    { The fight's chasers: the nearest monster after the player within
      MaxDist of Eye that it can't see (behind a corner, a wall); names in
      Ignore are left out. }
    function FightBoss(const Eye: TVector3; const MaxDist: Single; out Target: TVector3;
      out TargetName: String): Boolean;
    function FightThreat(const Eye: TVector3; const MaxDist: Single; const Ignore: String;
      out Target: TVector3; out TargetName: String): Boolean;
    { The fighting bot's hazards at the player's feet Feet (CGE): a
      trigger_hurt that is on (its volume grown by Margin) or a barrel that
      can still explode (within its splash radius plus Margin); What names
      it. }
    { Dormant: also the hurt volumes that are off but kill at once when
      something turns them on (le_hell's stompers: 9999) }
    function HazardAt(const Feet: TVector3; const Margin: Single; out What: String;
      const Dormant: Boolean = False): Boolean;
    { a hurt volume there that kills soon (lava: 25 or more a hit) }
    function DeadlyHazardAt(const Feet: TVector3; const Margin: Single; out What: String;
      const MinDamage: Integer = 25; const Dormant: Boolean = False): Boolean;
    { A monster's projectile that will pass within MissDist of the eye Eye
      (CGE) in the next Within seconds: Away is the horizontal way out of
      its path (CGE, unit), Proj the projectile. }
    function IncomingProjectile(const Eye: TVector3; const MissDist, Within, MaxSpeed: Single;
      out Away: TVector3; out Proj: TObject; out What: String): Boolean;
    { Per frame: the monster review's numbers (TD3Monster.Appeared...). }
    procedure TrackMonsters(const SecondsPassed: Single);
    { The monster review in the log (console "monsters", the fight's
      summary): the counts, then a line per monster: its spawn point and
      where it is, alive or dead, how far it went, its feet over the
      floor; FLOATING / SUNK / NEVER MOVED mark suspects. }
    procedure MonsterReport;
    { console dormancy: why a monster is dormant or not, and the closed
      portals that cut its area off from the player's }
    procedure DormancyReport(const Name: String);
    { why it is dormant or not: its area, connected, in the PVS, awake }
    function DormancyInfo(const ME: TD3ModelEntity): String;
    { a monster the hunt (fight 2) can go for: alive and shown }
    function MonsterHuntable(const Mon: TD3Monster): Boolean;
    { The slot of the strongest weapon the player has ammo for (the fists
      when there is none), -1 without weapons. }
    function BestFightSlot: Integer;
    { Run a script function in a new thread (console "call"). }
    procedure RunScriptFunction(const AName: String);
    { Saved games (doom3world_save.inc): the state as text, and back onto
      the freshly spawned map it was saved in. }
    function SaveState(const AMapName: String): String;
    function RestoreState(const Text: String): Boolean;
    { What the player takes to the next map (idPlayer::SavePersistantInfo,
      RestorePersistantInfo): the weapons, their clips, the ammo and the
      armor, as text lines; back onto a freshly spawned map. }
    function PersistentInfo: String;
    procedure RestorePersistentInfo(const Text: String);
    { The map of a saved game, '' if it isn't one. }
    class function SavedMapName(const Text: String): String;
    { "give all": full health and armor, every weapon, full ammo }
    procedure GiveAll;
    { Attack once (a demo script's fire): holds WEAPON_ATTACK until the
      weapon fires, or a second passes. }
    procedure AttackOnce;
    { idPlayer::SelectWeapon: switch to the weapon in a slot (if carried),
      lowering the current one first. }
    procedure SelectWeapon(const Slot: Integer);
    { The next (Delta 1) or previous (-1) carried weapon. }
    procedure NextWeapon(const Delta: Integer);
    { WEAPON_RELOAD for a frame }
    procedure ReloadWeapon;
    { The current weapon, nil before the first update or without a
      player def. }
    property Weapon: TD3Weapon read FWeapon;
    { The slot being switched to (or the current one). }
    property IdealSlot: Integer read FIdealSlot;
    { "PISTOL  12 / 24" for the HUD }
    function WeaponHudText: String;
    { The weapon's muzzle flash light while it shows (flashTime after a
      shot): where (CGE, world), its color and radius. False when there's
      none (then the built-in pistol's flash may show, SinceFire). }
    function MuzzleFlash(out Position, Color: TVector3; out Radius: Single): Boolean;
    { the weapon's flash light shader ("mtr_flashShader", '' none) }
    function MuzzleFlashShader: String;
    { when the weapon's last flash started (game time; its shader's time
      starts again with each) }
    function MuzzleFlashStart: Single;
    { The player's horizontal speed and the bob's sine (0..1), for tests }
    property PlayerSpeed: Single read FXYSpeed;
    { The view's bob (idPlayer::GetViewPos): add the offset (CGE) to the
      eye and the angles (Doom 3 pitch, yaw, roll) to the view angles.
      Zero when ViewBobEnabled is false or the player is dead. }
    function ViewBobOffset: TVector3;
    function ViewBobAngles: TVector3;
    { the view axis with the bob (Doom 3 rows) }
    function BobbedViewAxis: TMatrix3;
    property BobFracSin: Single read FBobFracSin;
    function MoveableOf(const E: TD3MapEntity): TD3Moveable;
    { a moveable item not picked up yet whose pickup box, grown by Margin,
      has P (Doom 3, world): not a floor to stand on, it goes away when
      touched }
    function MoveableItemAt(const P: TVector3; const Margin: Single): Boolean;
    { doom3world_entities.inc }
    function CmBox(const E: TD3MapEntity; out Box: TBox3D): Boolean;
    function MiscOf(const E: TD3MapEntity): TD3MiscEntity;
    { A func_securitycamera's view now (idSecurityCamera::GetRenderView):
      its rotation from the sweep's angles, its scanFov (both fovs in Doom
      3); False for other entities. }
    function SecurityCameraView(const E: TD3MapEntity; out Rot: TMatrix3; out FovY: Single): Boolean;
    procedure SpawnMisc(const E: TD3MapEntity);
    procedure SpawnPlat(const B: TD3BrushEntity);
    procedure SplashAt(const Position: TVector3; const DefName, Who: String; const Skip: TD3MiscEntity);
    function DamageMiscAt(const Point: TVector3; const Damage: Integer; const DefName: String): Boolean;
    procedure DamageMiscInRadius(const Position: TVector3; const Radius: Single; const Damage: Integer;
      const DefName: String; const Skip: TD3MiscEntity);
    procedure DamageMisc(const M: TD3MiscEntity; const Damage: Integer; const DefName: String);
    procedure KillMisc(const M: TD3MiscEntity);
    procedure CameraSetAlert(const M: TD3MiscEntity; const Mode: Integer);
    procedure CameraStartSweep(const M: TD3MiscEntity);
    procedure UpdateSecurityCamera(const M: TD3MiscEntity; const Feet: TVector3);
    procedure QuakeMisc(const M: TD3MiscEntity; const BySelf: Boolean);
    procedure UpdateMisc(const SecondsPassed: Single);
    { idBrittleFracture::Shatter: the surface in shards (one scene) that
      fall and go in 5 s (UpdateShatters). }
    procedure ShatterFracture(const M: TD3MiscEntity);
    procedure UpdateShatters(const SecondsPassed: Single);
    { shattered surfaces whose shards are still falling, and their shards }
    function ShatterCount: Integer;
    function ShardCount: Integer;
    { the shards' mean height (CGE Y; 0 without shards) }
    function ShardMeanHeight: Single;
    function ActivateMisc(const E: TD3MapEntity; const Cls, SC: String): Boolean;
    { doom3world_d3xp.inc }
    procedure SpawnVacuum;
    procedure ToggleVacuumSeparator(const E: TD3MapEntity);
    function AreaInVacuum(const Area: Integer): Boolean;
    procedure UpdateAir(const SecondsPassed: Single);
    function UpdateGrabber: Integer;
    { UpdateGrabber's projectiles and monsters: a catch nearer than
      BestAlong (0 none, 1 in reach, 2 caught), its release }
    function UpdateGrabberCatch(const Fwd, Eye: TVector3; const Held: Boolean;
      var BestAlong: Single): Integer;
    procedure ReleaseGrabberCatch(const Fwd: TVector3);
    property GrabbedProjectile: TD3Projectile read FGrabbedProjectile;
    property GrabbedMonster: TD3Monster read FGrabbedMonster;
    procedure UpdateThrownMoveables;
    procedure UpdateHarvest(const M: TD3MiscEntity);
    { idMoveable::ApplyImpulse on the moveable at Point (CGE world): its
      speed changes by Impulse / mass. False when none is there. }
    function PushMoveableAt(const Point, Impulse: TVector3): Boolean;
    { console "push <moveable> <x y z>": adds that velocity (Doom 3 units a
      second), optionally a spin (radians a second); False when no such
      moveable }
    function PushMoveable(const AName: String; const Velocity, Spin: TVector3): Boolean;
    { The player walks into moveables (idPush::ClipTranslationalPush as
      idPhysics_Player::SlideMove calls it): the ones its box, moved by
      Step (CGE world, this frame's walk), touches go along
      by that step (up to a wall) and get Doom 3's impulse (10 units a
      second ahead and up). Not the one it stands on. Returns their total mass (the walk slows by it). }
    { moveables at rest on M fall when it is pushed away }
    procedure WakeMoveablesOn(const M: TD3Moveable);
    { a moveable under the player's feet is a floor (its scene collides
      meanwhile); beside the body it is pushed, not solid }
    procedure UpdateMoveableStanding;
    { the top (Doom 3 z) of the highest moveable the player stands on }
    function StoodMoveableTop(out Top: Single): Boolean;
    function PlayerPushMoveables(const Step: TVector3; const SecondsPassed: Single): Single; overload;
    { Allowed is the step a moveable that can't go on (a wall behind it)
      leaves the player: it stops the move into its side }
    function PlayerPushMoveables(const Step: TVector3; const SecondsPassed: Single;
      out Allowed: TVector3): Single; overload;
    { console setorigin: a moveable, monster or character put there (Doom 3
      world, its feet / origin) }
    function SetEntityOrigin(const AName: String; const P: TVector3): Boolean;
    { idAI::KickObstacles on one moveable: from a monster at From (Doom 3
      world), away from it, a little up and to a random side, Force units a
      second (the impulse is the force times the mass) }
    procedure KickMoveable(const M: TD3Moveable; const From: TVector3; const Force: Single);
    { idGameLocal::RadiusPush on the moveables (CGE world position) }
    procedure PushMoveablesInRadius(const Position: TVector3; const Radius, Push: Single);
    { Throw a moveable at Velocity (Doom 3), its damage on for 2.5 s
      (idAI_Vagary::Event_ThrowObjectAtEnemy, idMoveable::EnableDamage) }
    procedure ThrowMoveable(const M: TD3Moveable; const Velocity: TVector3);
    { idAI::PredictTrajectory without the collision checks: the direction
      to launch at Speed from From to hit Target with Gravity (the lower
      arc), False when out of reach (then straight at it). Doom 3. }
    function BallisticDir(const From, Target: TVector3; const Speed, Gravity: Single;
      out Dir: TVector3): Boolean;
    { The location (an info_location's "location" key, lowercase; '' when
      none) of a portal area, or of a point in CGE coordinates, like
      idGameLocal::LocationForPoint. Locations spread from their area
      through portals, but not through closed doors or
      info_locationSeparator portals (idGameLocal::SpreadLocations). }
    function LocationOfArea(const Area: Integer): String;
    function LocationAt(const P: TVector3): String;
    { Where a monster at Pos (feet, Doom 3 coordinates) heads for to get to
      Goal: the next reachability of its AAS route (idAI::PathToGoal), or
      Goal itself (same area, no AAS, no route). }
    function RouteWaypoint(var Route: TD3Route; const Pos, Goal: TVector3;
      const ME: TD3ModelEntity = nil; const Radius: Single = 0): TVector3;
    { The AAS for this monster's size ("use_aas"; nil: the player's), or the
      aas48 when the map has none. }
    function AasFor(const ME: TD3ModelEntity): TD3AasFile;
    { Close or open the AAS areas at Door (in all the files loaded) when it
      got locked or unlocked, shut or opened. }
    procedure UpdateDoorAreas(const Door: TD3Mover);
    function ReachableArea(const Nav: TD3AasFile; const P: TVector3; const Size: Single): Integer;
    { The point a flyer at Pos (Doom 3 coordinates) heads for to get to
      Goal (idAASLocal::FlyPathToGoal): along its AAS route (walk, air
      and fly reachabilities) the furthest point it can fly straight to,
      Goal itself in the same area or without an AAS. }
    function FlyRouteWaypoint(var Route: TD3Route; const Pos, Goal: TVector3;
      const Radius, Height: Single; const ME: TD3ModelEntity = nil): TVector3;
    { Room for a box of that radius and height to fly straight from From to
      Dest (Doom 3 coordinates, origins at the box's bottom) }
    function FlyPathClear(const From, Dest: TVector3; const Radius, Height: Single): Boolean;
    { The AAS route from an entity to the player, for the console "aas". }
    function RouteStatus(const EntityName: String): String;
    { Where the level ends (Doom 3 coordinates): the trigger that fires
      the target_endlevel (through relays), else the target_endlevel. }
    function EndLevelGoal(out Goal: TVector3; out GoalName: String): Boolean;
    { A route for a noclip playthrough (console "route"), in Doom 3
      coordinates (feet): the AAS path over every travel type from From to
      Goal. When the AAS has no path between them (elevators, teleporters
      and scripted moves aren't always reachabilities), the closest pair of
      points of the part reachable from From and the part that reaches Goal
      is joined by a straight hop, its length is Gap. }
    function PlayerRoute(const From, Goal: TVector3; out Points: TD3PointArray;
      out Gap: Single; out AreaCount: Integer): Boolean;
    { A projectile of an entityDef (idProjectile: def_damage,
      def_splash_damage, fuse...) flying from From (CGE coordinates) with
      Velocity; nil if there's no such def. }
    function SpawnProjectile(const DefName, Owner: String; const From, Velocity: TVector3): TD3Projectile;
    { idAI::Event_TestAnimMove: room for the anim's movement (turned to
      Yaw) from where it stands: nothing in the way, no ledge }
    function AnimMoveClear(const A: TD3Actor; const AnimName: String; const Yaw: Single): Boolean;
    { the script's kill: dies like from a shot (not counted as a kill) }
    procedure KillActor(const A: TD3Actor);
    { its collision size: the monster's, else the entity's "size" (idAI:
      width and height, default 32 x 72) }
    function ActorRadius(const A: TD3Actor): Single;
    function ActorHeight(const A: TD3Actor): Single;
    { idAI::CreateProjectile: the monster's def_projectile, held at the
      joint until launched (nil without a def_projectile) }
    function CreateMissile(const A: TD3Actor; const JointName: String): TD3Projectile;
    { idAI::LaunchProjectile: num_projectiles of its def_projectile from
      the joint (the held one first) at the target (the player's chest
      when AtPlayer, else TargetPos when HasTarget, else straight ahead),
      wobbling by attack_accuracy, the yaw kept within attack_cone of its
      facing when ClampToCone, each spread by projectile_spread }
    function LaunchMissile(const A: TD3Actor; const JointName: String;
      const AtPlayer, HasTarget: Boolean; const TargetPos: TVector3;
      const ClampToCone: Boolean): TD3Projectile;
    { idAI::Event_LaunchMissile: one projectile from Origin along Angles
      (Doom 3 coordinates and pitch, yaw, roll) }
    function LaunchMissileFrom(const A: TD3Actor; const Origin, Angles: TVector3): TD3Projectile;
    { Game time (seconds since Spawn). }
    property Time: Single read FTime;
    property Map: TDoom3Map read FMap;
    { the mover the player rides when standing on Item (idPush carries what
      stands on a pusher: le_hell_post's boat over the lava): Item or the
      first of its parents that a script moves, a door / rotating / bobbing /
      pendulum brush, or a bound entity; nil for the world, actors and
      moveables }
    function RideTransform(const Item: TCastleTransform): TCastleTransform;
    { T (from RideTransform) is still a mover (only compares pointers: T
      may be freed meanwhile) }
    function IsRideTransform(const T: TCastleTransform): Boolean;
    { Whether the mover T carries the player standing on it by Delta in
      a frame (CGE coordinates, the eye at Eye before it): up to 200,
      or more when T is still under the eye moved by Delta. Doom 3
      pushes the player with whatever the mover's physics does (phobos1's
      monorail starts its spline 524 units ahead, the player on it);
      a mover put somewhere else under the player isn't under it then. }
    function RideCarries(const T: TCastleTransform; const Eye, Delta: TVector3): Boolean;
    { the view carried the player by Delta (CGE space) on a mover: not the
      player's own move, so riding a lift down isn't a fall (hellhole's start
      lift, 645 down, killed with damage_fatalfall) }
    procedure PlayerCarried(const Delta: TVector3);
    { Set by the view before Update: the mover the player stands on (nil:
      none) and the eye's place on it, so the trigger touches see the player
      carried along (the view moves the eye only after Update; at 0.5 s a
      frame phobos1's monorail carried its trigger_once_108 past the eye
      left behind) }
    procedure SetPlayerRide(const T: TCastleTransform; const Local, Eye: TVector3);
    property OnMessage: TD3MessageEvent read FOnMessage write FOnMessage;
  end;

const
  { Doom 3 player: eye at 68 above the feet, bounding box 32 wide }
  PlayerEyeHeight = 68;
  PlayerRadius = 16;
  { the player's entity handle for scripts (it's not a map entity) }
  PlayerHandle = $7FFFFF00;
  { the player's weapon's handle (its script object's self) }
  WeaponHandle = $7FFFFF01;
  { the projectile the weapon holds (createProjectile), until launched }
  HeldProjectileHandle = $7FFFFF02;
  { idPlayer's powerups (powerupEndTime indexes, idItemPowerup's "type") }
  PowerupBerserk = 0;
  PowerupInvisibility = 1;
  PowerupMegaHealth = 2;
  PowerupAdrenaline = 3;
  { Resurrection of Evil's (d3xp) }
  PowerupInvulnerability = 4;
  PowerupHelltime = 5;
  PowerupEnvirosuit = 6;
  PowerupEnvirotime = 7;
  { pm_airTics: the air supply in 1 / 60 s (30 seconds) }
  AirTicsMax = 1800;
  { idAI's moveType_t }
  MoveTypeDead = 0;
  MoveTypeAnim = 1;
  MoveTypeSlide = 2;
  MoveTypeFly = 3;
  MoveTypeStatic = 4;

var
  { Script objects of monsters that run their AI script (the others use the
    game's simple AI): the object or one it derives from. }
  ScriptedMonsterObjects: array of String;
  { "cinematic" 1 AI run their AI scripts (Doom 3); env
    CD3_CINEMATIC_SCRIPTS=0: they only play their anim when activated }
  CinematicScripts: Boolean = True;

{ A monster: a class named monster_*, or an idAI of another name whose
  script object is a monster's (the maps' own defs that inherit a monster:
  delta2a_imp, delta2a_fatty, alphalabs1_maggot3), unless it is a
  cinematic's actor ("cinematic") or plays a cinematic (D3CinematicAI). }
function D3IsMonster(const E: TD3MapEntity): Boolean;

{ An idAI with "num_cinematics": it only plays its anim1, anim2...
  (idAI::PlayCinematic), no AI script. }
function D3CinematicAI(const E: TD3MapEntity): Boolean;

{ Doom 3 angles (pitch down, yaw) of a direction in Doom 3 coordinates. }
{ Is ground of this normal (Doom 3 axes) too steep to walk on
  (idPhysics_Player's MIN_WALK_NORMAL)? }
function D3TooSteep(const Normal: TVector3): Boolean;
{ How much of a horizontal walking velocity is horizontal on ground of this
  normal: idPhysics_Player::WalkMove turns it along the slope and keeps its
  length, so slopes are walked slower seen from above. }
function D3SlopeScale(const Normal, Velocity: TVector3): Single;
{ One tic (up to 1/60 s) of sliding down ground too steep to walk on: the
  horizontal velocity loses its part into the slope, gets gravity's along
  it, without friction, at most 150 a second down (CheckGround). }
procedure D3SteepTic(var Velocity: TVector3; const Normal: TVector3; const H: Single);
{ One tic (up to 1/60 s) of the player's velocity on a ladder of the given
  normal, like idPhysics_Player::LadderMove: sideways only what this tic's
  acceleration gives, 100 a second towards the ladder, at most 100 up or
  down, and without an up or down wish gravity slows it to a stop. }
procedure D3LadderTic(var Velocity: TVector3; const Normal, WishVel: TVector3; const H: Single);
function D3DirPitch(const D: TVector3): Single;
function D3DirYaw(const D: TVector3): Single;


var
  { sounds go quieter by their path through the portals (console
    s_occlusion) }
  SoundOcclusion: Boolean = True;
  { a speaker heard through a portal plays from that portal's direction,
    as far away as its way through the portals (idSoundWorldLocal::
    ResolveOrigin; env CD3_SOUND_PORTAL_DIRECTION=0: from where it is,
    through the wall, only quieter) }
  SoundPortalDirection: Integer = -1;
  { the player pushes moveables it walks into (env CD3_PLAYER_PUSH=0 off);
    -1: not read yet }
  PlayerPush: Integer = -1;
  { a moveable that can't go on stops the player; env CD3_PLAYER_PUSH_BLOCKS=0:
    walked through }
  PlayerPushBlocks: Integer = -1;
  { moveables hit each other; env CD3_MOVEABLES_COLLIDE=0: they pass through }
  MoveablesCollide: Integer = -1;
  { the player stands on moveables; env CD3_MOVEABLES_STAND=0: falls through }
  MoveablesStand: Integer = -1;

{ A point within a looping sound of Count steps where a light named Name
  starts it (0 .. Count - 1, the same for a name every run): Doom 3 starts
  them at random points (idSoundEmitterLocal::StartSound). }
function D3SoundStartPoint(const Name: String; const Count: Integer): Integer;

implementation

uses
  Math,
  CastleLog, CastleUtils, CastleQuaternions,
  Generics.Defaults,
  CastleShapes, CastleTriangles,
  Doom3Files, Doom3Bfg, Doom3VorbisSound, Doom3Collision, Doom3Lexer, Doom3Expressions, Doom3StaticModels, Doom3Scene,
  Doom3AF, Doom3Images, Doom3LightEffects, Doom3Settings,
  CastleInternalSoundFile;

var
  { env CD3_DOOR_NEEDS_MOVE=0: an awake monster in a door's trigger opens it
    even standing still (before 2026-12-14) }
  DoorNeedsMove: Boolean = True;
  { env CD3_AVOID_OBSTACLES=0: monsters walk into each other and moveables
    (before 2026-12-11); -1 until read }
  AvoidObstaclesOn: Integer = -1;


const
  MonsterWalkSpeed = 90;
  { seconds a gibbed body takes to shrivel away }
  GibShrivelTime = 1.0;
  MonsterSightRange = 1200;
  MonsterMeleeRange = 64;
  MonsterAttackDelay = 1.1;
  MonsterDamage = 10;
  PistolDamage = 14;
  PistolDelay = 0.35;
  { Doom 3 BFG's flashlight_batteryDrainTimeMS, _batteryChargeTimeMS,
    _minActivatePercent, _batteryFlickerPercent }
  FlashlightDrainTime = 30.0;
  FlashlightChargeTime = 3.0;
  FlashlightMinActivate = 0.25;
  FlashlightFlickerChance = 0.1;

{ TD3Trigger }

function TD3Trigger.Touches(const B: TBox3D): Boolean;

  function TouchesBoxes(const Whole: TBox3D; const Ps: array of TBox3D; const BB: TBox3D): Boolean;
  var
    I: Integer;
  begin
    Result := Whole.Collision(BB);
    if Result and (Length(Ps) > 0) then
    begin
      for I := 0 to High(Ps) do
        if Ps[I].Collision(BB) then
          Exit(True);
      Result := False;
    end;
  end;

begin
  if not Box.Collision(B) then
    Exit(False);
  if Placed then
    Result := TouchesBoxes(BoxBase, PartsBase, B.Transform(PlacementInv))
  else
    Result := TouchesBoxes(Box, Parts, B);
end;

function TD3Trigger.ContainsPoint(const P: TVector3): Boolean;

  function InBoxes(const Whole: TBox3D; const Ps: array of TBox3D; const PP: TVector3): Boolean;
  var
    I: Integer;
  begin
    Result := Whole.Contains(PP);
    if Result and (Length(Ps) > 0) then
    begin
      for I := 0 to High(Ps) do
        if Ps[I].Contains(PP) then
          Exit(True);
      Result := False;
    end;
  end;

begin
  if Placed then
    Result := InBoxes(BoxBase, PartsBase, PlacementInv.MultPoint(P))
  else
    Result := InBoxes(Box, Parts, P);
end;

function TD3Trigger.TryRayEntrance(out Hit: TVector3; const Origin, Dir: TVector3): Boolean;

  function RayBoxes(out HitB: TVector3; const Whole: TBox3D; const Ps: array of TBox3D;
    const O, D: TVector3): Boolean;
  var
    I: Integer;
    H: TVector3;
  begin
    if Length(Ps) = 0 then
      Exit(Whole.TryRayEntrance(HitB, O, D));
    Result := False;
    HitB := TVector3.Zero;
    for I := 0 to High(Ps) do
      if Ps[I].TryRayEntrance(H, O, D) and
         ((not Result) or (PointsDistance(O, H) < PointsDistance(O, HitB))) then
      begin
        HitB := H;
        Result := True;
      end;
  end;

begin
  if Placed then
  begin
    Result := RayBoxes(Hit, BoxBase, PartsBase, PlacementInv.MultPoint(Origin),
      PlacementInv.MultDirection(Dir));
    if Result then
      Hit := Placement.MultPoint(Hit);
  end else
    Result := RayBoxes(Hit, Box, Parts, Origin, Dir);
end;

function TD3Trigger.TouchGoal: TVector3;

  function BoxVolume(const B: TBox3D): Single;
  begin
    Result := B.SizeX * B.SizeY * B.SizeZ;
  end;

var
  I, Best: Integer;
  B: TBox3D;
begin
  B := Box;
  if Length(Parts) > 0 then
  begin
    Best := 0;
    for I := 1 to High(Parts) do
      if BoxVolume(Parts[I]) > BoxVolume(Parts[Best]) then
        Best := I;
    B := Parts[Best];
  end;
  Result := B.Center;
  Result.Y := B.Data[0].Y;
end;

procedure TD3Trigger.TransformParts(const Matrix: TMatrix4; const FromBase: Boolean);
var
  I: Integer;
begin
  if FromBase then
  begin
    SetLength(Parts, Length(PartsBase));
    for I := 0 to High(PartsBase) do
      Parts[I] := PartsBase[I].Transform(Matrix);
  end else
    for I := 0 to High(Parts) do
      Parts[I] := Parts[I].Transform(Matrix);
end;

{ TD3Mover }

{ Doom 3 angles (pitch down, yaw) of a direction in Doom 3 coordinates,
  and back (idVec3::ToAngles, idAngles::ToForward). }
function D3TooSteep(const Normal: TVector3): Boolean;
begin
  Result := Normal.Z < 0.7;
end;

function D3SlopeScale(const Normal, Velocity: TVector3): Single;
var
  V, Along: TVector3;
begin
  Result := 1;
  V := Vector3(Velocity.X, Velocity.Y, 0);
  if V.Length < 0.001 then
    Exit;
  Along := V - Normal * TVector3.DotProduct(Normal, V);
  if Along.Length > 0.001 then
    Result := Vector2(Along.X, Along.Y).Length / Along.Length;
end;

procedure D3SteepTic(var Velocity: TVector3; const Normal: TVector3; const H: Single);
const
  Gravity = 1066;
  MaxDown = 150;
var
  Side: TVector3;
  Flat, Down, Most: Single;
begin
  Side := Vector3(Normal.X, Normal.Y, 0);
  Flat := Side.Length;
  if (Flat < 0.001) or (Normal.Z < 0.001) then
    Exit;
  Side := Side / Flat;
  Down := TVector3.DotProduct(Velocity, Side);
  Velocity := Velocity - Side * Down;
  Most := MaxDown * Normal.Z / Flat;
  Velocity := Velocity + Side * Min(Max(Down, 0) + Gravity * Flat * Normal.Z * H, Max(Most, Down));
end;

procedure D3LadderTic(var Velocity: TVector3; const Normal, WishVel: TVector3; const H: Single);
const
  { PM_ACCELERATE, PM_LADDERSPEED, g_gravity }
  Accelerate = 10;
  LadderSpeed = 100;
  Gravity = 1066;
var
  Dir: TVector3;
  WishSpeed, Add: Single;
begin
  Velocity := Vector3(0, 0, Velocity.Z) - Normal * 100;
  Dir := TVector3.Zero;
  WishSpeed := WishVel.Length;
  if WishSpeed > 0.001 then
  begin
    Dir := WishVel / WishSpeed;
    Add := WishSpeed - TVector3.DotProduct(Velocity, Dir);
    if Add > 0 then
      Velocity := Velocity + Dir * Min(Accelerate * H * WishSpeed, Add);
  end;
  Velocity.Z := EnsureRange(Velocity.Z, -LadderSpeed, LadderSpeed);
  if Abs(Dir.Z) < 0.0001 then
  begin
    if Velocity.Z > 0 then
      Velocity.Z := Max(0, Velocity.Z - Gravity * H)
    else
      Velocity.Z := Min(0, Velocity.Z + Gravity * H);
  end;
end;

function D3DirPitch(const D: TVector3): Single;
begin
  Result := -RadToDeg(ArcTan2(D.Z, Sqrt(Sqr(D.X) + Sqr(D.Y))));
end;

function D3DirYaw(const D: TVector3): Single;
begin
  Result := RadToDeg(ArcTan2(D.Y, D.X));
end;

function D3Forward(const Pitch, Yaw: Single): TVector3;
var
  SP, CP, SY, CY: Single;
begin
  SinCos(DegToRad(Pitch), SP, CP);
  SinCos(DegToRad(Yaw), SY, CY);
  Result := Vector3(CP * CY, CP * SY, -SP);
end;

function Normalize180(const A: Single): Single;
begin
  Result := A - 360 * Floor((A + 180) / 360);
end;

{ The distance from segment A..B to the player's axis (Feet to Eye),
  sampled at 9 points; CGE coordinates. }
function SegmentToPlayerDistance(const A, B, Feet, Eye: TVector3): Single;
var
  K: Integer;
  Q, Closest: TVector3;
begin
  Result := MaxSingle;
  for K := 0 to 8 do
  begin
    Q := A + (B - A) * (K / 8);
    Closest := Vector3(Eye.X, EnsureRange(Q.Y, Feet.Y, Eye.Y), Eye.Z);
    Result := Min(Result, (Q - Closest).Length);
  end;
end;

procedure TD3Mover.Open;
begin
  if Locked or (Kind <> mkDoor) then
    Exit;
  if State in [dsClosed, dsClosing] then
  begin
    State := dsOpening;
    if (Sounds <> nil) and (SoundOpen <> nil) then
      Sounds.Play(SoundOpen);
  end;
  Timer := 0;
end;

procedure TD3Mover.Close;
begin
  if State in [dsOpen, dsOpening] then
  begin
    State := dsClosing;
    if (Sounds <> nil) and (SoundClose <> nil) then
      Sounds.Play(SoundClose);
  end;
end;

procedure TD3Mover.Update(const SecondsPassed: Single);
var
  Step, S: Single;
  Q: TQuaternion;
  R: TVector4;
begin
  Time := Time + SecondsPassed;
  case Kind of
    mkBobbing, mkPendulum:
      begin
        { idExtrapolate DECELSINE: sin(t / duration * pi / 2) * duration *
          sqrt(1/2) * speed, from Phase on }
        S := 0;
        if (Duration > 0) and (Time > Phase) then
          S := Sin((Time - Phase) / Duration * Pi / 2) * Duration * Sqrt(0.5);
        if Kind = mkBobbing then
          Brush.Scene.Translation := BasePos + D3ToCge(BobDelta * S)
        else
        begin
          { idAngles(0, 0, roll): a roll about the entity's own x axis }
          Q := QuatFromAxisAngle(BaseRotation) *
            QuatFromAxisAngle(D3ToCge(Vector3(1, 0, 0)), DegToRad(SwingSpeed * S));
          R := Q.ToAxisAngle;
          { the identity (no swing, no base rotation) has no axis }
          if IsNan(R.X) or IsNan(R.W) or R.XYZ.IsZero then
            R := Vector4(0, 1, 0, 0);
          Brush.Scene.Rotation := R;
        end;
      end;
    mkRotating:
      if Running then
      begin
        Angle := Angle + RotSpeed * SecondsPassed;
        Brush.Scene.Rotation := Vector4(RotAxis, DegToRad(Angle));
      end;
    mkDoor:
      begin
        if Distance <= 0 then
          Exit;
        Step := Speed * SecondsPassed / Distance;
        case State of
          dsOpening:
            begin
              Progress := Min(1, Progress + Step);
              if Progress >= 1 then
              begin
                State := dsOpen;
                Timer := 0;
                JustOpened := True;
              end;
            end;
          dsOpen:
            if (Wait >= 0) and not Toggle then
            begin
              Timer := Timer + SecondsPassed;
              if Timer >= Wait then
                Close;
            end;
          dsClosing:
            begin
              Progress := Max(0, Progress - Step);
              if Progress <= 0 then
              begin
                State := dsClosed;
                JustClosed := True;
              end;
            end;
          else ;
        end;
        if Master <> nil then
        begin
          Brush.Scene.Translation := ClosedPos + (Master.Translation - MasterStart) + MoveDir * (Distance * Progress);
          TriggerBox := TriggerBoxBase.Translate(Master.Translation - MasterStart);
        end else
          Brush.Scene.Translation := ClosedPos + MoveDir * (Distance * Progress);
      end;
  end;
end;

{ TD3Elevator }

function TD3Elevator.FloorIndex(const Floor: Integer): Integer;
begin
  for Result := 0 to High(Floors) do
    if Floors[Result].Floor = Floor then
      Exit;
  Result := -1;
end;

{ TD3Monster }

destructor TD3Monster.Destroy;
begin
  FreeAndNil(Ragdoll);
  inherited Destroy;
end;

function TD3Monster.Position: TVector3;
begin
  Result := Model.Holder.Translation;
end;

function TD3Monster.Center: TVector3;
begin
  Result := Model.Holder.Translation + Vector3(0, Height / 2, 0);
end;

{ TD3Speaker }

destructor TD3Speaker.Destroy;
begin
  { the transform owns the sound source behavior }
  FreeAndNil(Transform);
  inherited Destroy;
end;

{ TD3Game }

type
  { Scripts' view of the game: forwards to TD3Game. }
  TD3GameScriptHost = class(TD3ScriptHost)
    Game: TD3Game;
    constructor Create(const AGame: TD3Game);
    function FindEntity(const AName: String): Integer; override;
    function EntityName(const E: Integer): String; override;
    function EntityBusy(const E: Integer): Boolean; override;
    function SwitchState(const T: TD3ScriptThread): Boolean; override;
    function EntityObject(const E: Integer): TD3ScriptObject; override;
    function CallEvent(const Thread: TD3ScriptThread; const Target: Integer;
      const Event: TD3ScriptEvent; const Args: TD3ValueArray;
      var EventResult: TD3Value): Boolean; override;
  end;

constructor TD3GameScriptHost.Create(const AGame: TD3Game);
begin
  inherited Create;
  Game := AGame;
end;

function TD3GameScriptHost.FindEntity(const AName: String): Integer;
begin
  Result := Game.ScriptFindEntity(AName);
end;

function TD3GameScriptHost.EntityName(const E: Integer): String;
begin
  Result := Game.ScriptEntityName(E);
end;

function TD3GameScriptHost.EntityBusy(const E: Integer): Boolean;
begin
  Result := Game.ScriptEntityBusy(E);
end;

function TD3GameScriptHost.SwitchState(const T: TD3ScriptThread): Boolean;
begin
  Result := Game.ScriptSwitchState(T);
end;

function TD3GameScriptHost.EntityObject(const E: Integer): TD3ScriptObject;
begin
  Result := Game.ScriptEntityObject(E);
end;

function TD3GameScriptHost.CallEvent(const Thread: TD3ScriptThread; const Target: Integer;
  const Event: TD3ScriptEvent; const Args: TD3ValueArray; var EventResult: TD3Value): Boolean;
begin
  Result := Game.ScriptEvent(Thread, Target, Event, Args, EventResult) or
    Game.MiscScriptEvent(Thread, Target, Event.Name, Args, EventResult);
end;

constructor TD3Game.Create(const AMap: TDoom3Map);
begin
  inherited Create;
  FMap := AMap;
  FPlayerPhysics := TD3PlayerPhysics.Create;
  FPlayerPhysics.OnGather := @GatherPlayerClip;
  FMonsterSoup := TD3ClipSoup.Create;
  FCameraChainTime := -1;
  FFlashlightBattery := FlashlightDrainTime;
  DormancyEnabled := True;
  DormantConnected := GetEnvironmentVariable('CD3_DORMANT_CONNECTED') <> '0';
  MeleeKickDir := GetEnvironmentVariable('CD3_MELEE_KICKDIR') <> '0';
  MissingAnimKeeps := GetEnvironmentVariable('CD3_MISSING_ANIM_KEEPS') <> '0';
  TorsoChannels := GetEnvironmentVariable('CD3_TORSO_CHANNEL') <> '0';
  SpawnThinkFrames := StrToIntDef(GetEnvironmentVariable('CD3_SPAWN_THINK_FRAMES'), 6);
  OverrideAnims := GetEnvironmentVariable('CD3_OVERRIDE_ANIM') <> '0';
  MoverTics := GetEnvironmentVariable('CD3_MOVER_TICS') <> '0';
  FrameTics := MoverTics and (GetEnvironmentVariable('CD3_FRAME_TICS') <> '0');
  ActorLands := GetEnvironmentVariable('CD3_ACTOR_LANDS') <> '0';
  CinematicHidesPlayer := GetEnvironmentVariable('CD3_CINEMATIC_HIDES_PLAYER') <> '0';
  ParticlePauseTime := -1;
  Broadphase := GetEnvironmentVariable('CD3_BROADPHASE') <> '0';
  FBroadTime := -1;
  FMovers := specialize TObjectList<TD3Mover>.Create(True);
  FElevators := specialize TObjectList<TD3Elevator>.Create(True);
  FBrass := specialize TObjectList<TD3Brass>.Create(True);
  FShatters := specialize TObjectList<TD3Shatter>.Create(True);
  FBrassDue := -1;
  RagdollEnabled := True;
  ShowBrass := True;
  ShowGun := True;
  AutoReload := True;
  AutoSwitch := True;
  FMonsters := specialize TObjectList<TD3Monster>.Create(True);
  FSpeakers := specialize TObjectList<TD3Speaker>.Create(True);
  FSounds := specialize TObjectDictionary<String, TCastleSound>.Create([doOwnsValues]);
  FSoundLastFile := specialize TDictionary<String, Integer>.Create;
  FSoundEnvelopes := specialize TDictionary<String, TD3Envelope>.Create;
  FTriggers := specialize TObjectList<TD3Trigger>.Create(True);
  FRouteIgnoredDamage := TStringList.Create;
  FEntities := specialize TDictionary<String, TD3MapEntity>.Create;
  FPending := specialize TList<TD3PendingTargets>.Create;
  FBindings := specialize TObjectList<TD3Binding>.Create(True);
  FHandles := specialize TDictionary<String, Integer>.Create;
  FScriptMovers := specialize TObjectDictionary<Integer, TD3ScriptMover>.Create([doOwnsValues]);
  FScriptHost := TD3GameScriptHost.Create(Self);
  FCameraAnims := specialize TObjectDictionary<String, TD3CameraAnim>.Create([doOwnsValues]);
  FLightFades := specialize TList<TD3LightFade>.Create;
  FAnimated := specialize TObjectList<TD3Animated>.Create(True);
  FActors := specialize TObjectList<TD3Actor>.Create(True);
  FActorByHandle := specialize TDictionary<Integer, TD3Actor>.Create;
  FProjectiles := specialize TObjectList<TD3Projectile>.Create(True);
  FFadingLights := specialize TObjectList<TD3FadingLight>.Create(True);
  FCombatNodes := specialize TObjectList<TD3CombatNode>.Create(True);
  FMoveables := specialize TObjectList<TD3Moveable>.Create(True);
  FMisc := specialize TObjectList<TD3MiscEntity>.Create(True);
  FSpawnArgs := TStringList.Create;
  FAirTics := AirTicsMax;
  FGrabDistance := 192;
  FItems := specialize TObjectList<TD3Item>.Create(True);
  FPreparedViews := specialize TObjectList<TD3Md5Instance>.Create(True);
  FAmmo := specialize TDictionary<String, Integer>.Create;
  FCarried := TStringList.Create;
  FSoundSources := specialize TDictionary<Integer, TCastleSoundSource>.Create;
  FSoundTransforms := specialize TObjectList<TCastleTransform>.Create(True);
  FScriptSounds := specialize TObjectDictionary<String, TCastlePlayingSoundSource>.Create([doOwnsValues]);
  FCounts := specialize TDictionary<String, Integer>.Create;
  FRelayNext := specialize TDictionary<String, Single>.Create;
  FFxTimers := specialize TList<TD3FxEntityTimer>.Create;
  FFxGone := TStringList.Create;
  FFxGone.Sorted := True;
  FFxGone.Duplicates := dupIgnore;
  FBrokenLights := TStringList.Create;
  FBrokenLights.Sorted := True;
  FBrokenLights.Duplicates := dupIgnore;
  FUnsupported := TStringList.Create;
  FUnsupported.Sorted := True;
  FOneShotSeen := TStringList.Create;
  FMd5DeformLogged := TStringList.Create;
  FOneShotSeen.Sorted := True;
  FEmitters := specialize TObjectList<TD3ParticleEmitter>.Create(True);
  FMd5Deforms := specialize TObjectList<TD3Md5DeformEmitter>.Create(True);
  FAttachments := specialize TObjectList<TD3Attachment>.Create(True);
  FScriptLights := specialize TObjectList<TD3ScriptLight>.Create(True);
  FEmitterEntities := specialize TObjectList<TD3EmitterEntity>.Create(True);
  FScriptSpawned := specialize TList<TD3MapEntity>.Create;
  FRemovedSpawned := TStringList.Create;
  FRemovedNames := TStringList.Create;
  FRemovedNames.Sorted := True;
  FRemovedNames.Duplicates := dupIgnore;
  FFx := specialize TObjectList<TD3Fx>.Create(True);
  FDecals := TD3DecalSystem.Create(nil);
  FPdas := TStringList.Create;
  FEmails := TStringList.Create;
  FVideos := TStringList.Create;
  FEntityFades := specialize TList<TD3EntityFade>.Create;
  FInfluences := specialize TObjectList<TD3Influence>.Create(True);
  Health := 100;
  FIdealSlot := -1;
  ViewBobEnabled := True;
  StaminaMax := 24;
  StaminaRate := 0.75;
  StaminaThreshold := 45;
  ThirdPersonRange := 80;
  FEyeHeight := PlayerEyeHeight;
  ThirdPersonClip := True;
  FLandTime := -1000;
  FLastDamageTime := -1000;
  FPainDebounce := -1000;
  FLastArmorPulse := -1000;
  FDvFinish := -1000;
  FStepUpTime := -1000;
end;

destructor TD3Game.Destroy;
begin
  Clear;
  FHangingFigures.Free;
  FPlayerPhysics.Free;
  FMonsterSoup.Free;
  FMovers.Free;
  FElevators.Free;
  FBrass.Free;
  FShatters.Free;
  FMonsters.Free;
  FSpeakers.Free;
  FSounds.Free;
  FSoundLastFile.Free;
  FSoundEnvelopes.Free;
  FScriptLights.Free;
  FFadingLights.Free;
  FTriggers.Free;
  FRouteIgnoredDamage.Free;
  FEntities.Free;
  FPending.Free;
  FBindings.Free;
  FCounts.Free;
  FRelayNext.Free;
  FFxTimers.Free;
  FFxGone.Free;
  FBrokenLights.Free;
  FUnsupported.Free;
  FOneShotSeen.Free;
  FMd5DeformLogged.Free;
  FFx.Free;
  FEmitterEntities.Free;
  FScriptSpawned.Free;
  FRemovedSpawned.Free;
  FRemovedNames.Free;
  FMd5Deforms.Free;
  FEmitters.Free;
  FreeAndNil(FDecals);
  FreeAndNil(FPdas);
  FreeAndNil(FEmails);
  FreeAndNil(FVideos);
  FreeAndNil(FEntityFades);
  FreeAndNil(FInfluences);
  FreeAndNil(FPdaPlaying);
  FreeAndNil(FScript);
  FScriptHost.Free;
  FHandles.Free;
  FScriptMovers.Free;
  FCameraAnims.Free;
  FLightFades.Free;
  FAnimated.Free;
  FActors.Free;
  FActorByHandle.Free;
  FProjectiles.Free;
  FCombatNodes.Free;
  FMoveables.Free;
  FMisc.Free;
  FSpawnArgs.Free;
  FItems.Free;
  FreeAndNil(FPreparedViews);
  FreeAndNil(FPreparedViewsHolder);
  FAmmo.Free;
  FCarried.Free;
  FScriptSounds.Free;
  FSoundSources.Free;
  FSoundTransforms.Free;
  inherited Destroy;
end;

procedure TD3Game.Message(const S: String);
begin
  WritelnLog('Doom3World', 'Message: ' + S);
  if Assigned(FOnMessage) then
    FOnMessage(S);
end;

procedure TD3Game.SetShaderGlobal(const Index: Integer; const Value: Single);
begin
  if (Index < 0) or (Index > High(D3ShaderGlobals)) then
    Exit;
  if D3ShaderGlobals[Index] = Value then
    Exit;
  D3ShaderGlobals[Index] := Value;
  Inc(FShaderGlobalSets);
  if FShaderGlobalSets <= 3 then
    WritelnLog('Doom3World', 'Shader global%d = %.3f (sys.setShaderParm)', [Index, Value]);
end;

function TD3Game.ShaderGlobalsText: String;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(D3ShaderGlobals) do
    Result := Result + Format('global%d %.3f ', [I, D3ShaderGlobals[I]]);
  Result := Trim(Result) + Format(' (%d changes)', [FShaderGlobalSets]);
end;

procedure TD3Game.Clear;
var
  GlobalIndex: Integer;
begin
  { Doom 3's idGameLocal::Clear: the global shader parameters are 0 }
  for GlobalIndex := 0 to High(D3ShaderGlobals) do
    D3ShaderGlobals[GlobalIndex] := 0;
  FShaderGlobalSets := 0;
  FClipModel := nil;
  FPlayerPhysics.Reset(TVector3.Zero);
  FShooters := nil;
  FTriggerFeetSet := False;
  { idPlayer::Init: no bloom }
  FBloomEnabled := False;
  FBloomSpeed := 1;
  FBloomIntensity := -0.01;
  FMountedFlashlight := (D3Fs <> nil) and D3Fs.IsBfg;
  FMountedLightOn := False;
  FMountedOnBeforeCinematic := False;
  FMountedInCinematic := False;
  FMountedFlicker := False;
  FFlashlightBattery := FlashlightDrainTime;
  FPreparedViews.Clear;
  FreeAndNil(FPreparedViewsHolder);
  FSoundDistValid := False;
  FSoundPortalLogged := 0;
  FSoundAnchorLogged := 0;
  FAreaPortals := nil;
  FreeAndNil(FAas);
  FreeAndNil(FAasFiles);
  FLocations := nil;
  FCombatNodes.Clear;
  FMoveables.Clear;
  FMisc.Clear;
  FSecurity := '';
  FGrabbed := nil;
  FGrabbedProjectile := nil;
  FGrabbedMonster := nil;
  FGrabEnabled := False;
  FGrabFired := 0;
  FPreviousWeaponName := '';
  FSpawnArgs.Clear;
  SetLength(FSpawnedFx, 0);
  FSpawnedMovers := 0;
  FSpawnedEmitters := 0;
  FSpawnedStatics := 0;
  FStreamedSounds := 0;
  FScriptSpawned.Clear;
  FRemovedSpawned.Clear;
  FRemovedNames.Clear;
  FPortalSky := nil;
  FBrass.Clear;
  FShatters.Clear;
  FBrassDue := -1;
  FreeAndNil(FRagdoll);
  if FHangingFigures <> nil then
    FHangingFigures.Clear;
  FPlayerGibbed := False;
  FItems.Clear;
  FMovers.Clear;
  FElevators.Clear;
  FMonsters.Clear;
  FSpeakers.Clear;
  FLightSounds := nil;
  FTriggers.Clear;
  FEntities.Clear;
  FPending.Clear;
  FBindings.Clear;
  FLightBindings := nil;
  FClaws := nil;
  FPointBindings := nil;
  FCounts.Clear;
  FRelayNext.Clear;
  FStateSwitch := nil;
  FFxTimers.Clear;
  FFxGone.Clear;
  FBrokenLights.Clear;
  SetLength(FCrushers, 0);
  FCrushersFound := False;
  FRideFrom := nil;
  FUnsupported.Clear;
  FOneShotSeen.Clear;
  FActors.Clear;
  FActorByHandle.Clear;
  { before the VM (it owns the weapon's thread) and the map }
  FreeAndNil(FWeapon);
  if (FPlayerModel <> nil) and (FPlayerHolder <> nil) then
    FPlayerHolder.Remove(FPlayerModel.Scene);
  FreeAndNil(FPlayerModel);
  FreeAndNil(FPlayerHolder);
  FPlayerAnim := '';
  FreeAndNil(FScript);
  FHandles.Clear;
  FScriptMovers.Clear;
  FCameraEntity := nil;
  FCameraAnim := nil;
  FCameraChainTime := -1;
  FSkipUntil := 0;
  FSkipRanOut := False;
  if FSkipping then
    SoundEngine.Volume := FSkipVolume;
  FSkipping := False;
  FFadeFrom := Vector4(0, 0, 0, 0);
  FFadeTo := Vector4(0, 0, 0, 0);
  FFadeTime := 0;
  FTeleportPending := False;
  FTeleportExit := nil;
  FTeleportView := nil;
  FLightFades.Clear;
  FAnimated.Clear;
  { before the VM goes (it owns the actors' threads) }
  FActors.Clear;
  FActorByHandle.Clear;
  FProjectiles.Clear;
  FFadingLights.Clear;
  FBroadCount := 0;
  FBroadMapCount := -1;
  FBroadTime := -1;
  { the FX before their emitters and lights go }
  FFx.Clear;
  FEmitterEntities.Clear;
  FMd5Deforms.Clear;
  FAttachments.Clear;
  FEmitters.Clear;
  FScriptLights.Clear;
  FDecals.Clear;
  FGuiFocus := nil;
  FTalkFocus := nil;
  FGuiAttackDown := False;
  FPdas.Clear;
  FEmails.Clear;
  FVideos.Clear;
  FObjectives := nil;
  FMissionObjective := '';
  FTipTitle := '';
  FTipText := '';
  FObjectiveNotice := '';
  FObjectiveRemovals := nil;
  FRadioUntil := 0;
  FRadioEntity := nil;
  FFovTo := 0;
  FFovTime := 0;
  FEntityFades.Clear;
  FInfluences.Clear;
  StopPdaSound;
  FInfluenceLevel := 0;
  FInfluenceMaterial := '';
  FInfluenceSkin := '';
  FInfluenceRadius := 0;
  FEndLevelMap := '';
  FWeaponsDisabled := False;
  FSelectWeaponName := '';
  ProjectilesLaunched := 0;
  ClearScriptSounds;
  FTime := 0;
  ActivationCount := 0;
end;

function TD3Game.SoundFromShader(const ShaderName: String): TCastleSound;
const
  { Doom 3 sound shader distances are in meters, the world in inches }
  MetersToUnits = 39.37;
var
  Shader: TD3SoundShader;
  Key: String;
  I, Last: Integer;
begin
  Result := nil;
  if ShaderName = '' then
    Exit;
  Key := LowerCase(ShaderName);
  Shader := Decls.SoundShader(ShaderName);
  if (Shader = nil) or (Shader.Files.Count = 0) then
  begin
    if not FSounds.ContainsKey(Key) then
    begin
      { Doom 3 BFG has shaders without files (the fat zombie's
        attackmelee_1): silent there too }
      if Shader <> nil then
        WritelnLog('Doom3World', 'Sound shader "%s" has no sound files', [ShaderName])
      else
        WritelnLog('Doom3World', 'Sound shader "%s" not found', [ShaderName]);
      FSounds.Add(Key, nil);
    end;
    Exit;
  end;
  { idSoundShader: a random one of its files each time, not the last one
    again }
  I := 0;
  if Shader.Files.Count > 1 then
  begin
    I := Random(Shader.Files.Count);
    if FSoundLastFile.TryGetValue(Key, Last) and (I = Last) then
      I := (I + 1) mod Shader.Files.Count;
    FSoundLastFile.AddOrSetValue(Key, I);
    Key := Key + '#' + IntToStr(I);
  end;
  if FSounds.TryGetValue(Key, Result) then
    Exit;
  if D3Fs.FileExists(Shader.Files[I]) then
  begin
    Result := TCastleSound.Create(nil);
    { music and long loops are decoded while they play }
    Result.Stream := D3SoundStreamed(Shader.Files[I]);
    if Result.Stream then
    begin
      Inc(FStreamedSounds);
      if FStreamedSounds <= 3 then
        WritelnLog('Doom3World', 'Sound "%s" is streamed (%d KB)', [Shader.Files[I], D3Fs.FileSize(Shader.Files[I]) div 1024]);
    end;
    Result.Url := D3FsUrl(Shader.Files[I]);
    Result.ReferenceDistance := Max(1, Shader.MinDistance) * MetersToUnits;
    Result.MaxDistance := Max(Shader.MinDistance + 1, Shader.MaxDistance) * MetersToUnits;
    { volume is in dB }
    Result.Volume := Min(1, Power(10, Shader.Volume / 20));
  end else
    WritelnLog('Doom3World', 'Sound file "%s" of "%s" not found', [Shader.Files[I], ShaderName]);
  FSounds.Add(Key, Result);
end;

function TD3Game.SoundEnvelope(const Url: String): TD3Envelope;
var
  Table: TBytes;
  Stream: TStream;
  F: TSoundFile;
  Samples: PSmallInt;
  Frames, Block, Window, Blocks, B, I, High_, Low_, V: Integer;
  Channels: Cardinal;
begin
  Result := nil;
  if Url = '' then
    Exit;
  if FSoundEnvelopes.TryGetValue(Url, Result) then
    Exit;
  { Doom 3 BFG's sounds have their amplitudes with them
    (idSoundSample_XAudio2::GetAmplitude: 255 is 1) }
  if D3Fs.IsBfg and (Copy(Url, 1, 6) = 'd3fs:/') then
  begin
    Stream := D3Fs.OpenGenerated(Copy(Url, 7, MaxInt));
    if Stream <> nil then
    begin
      try
        Table := BfgSoundAmplitude(Stream);
      finally
        FreeAndNil(Stream);
      end;
      if Length(Table) > 0 then
      begin
        SetLength(Result, Length(Table));
        for B := 0 to High(Table) do
          Result[B] := Table[B] / 255;
        FSoundEnvelopes.Add(Url, Result);
        Exit;
      end;
    end;
  end;
  try
    F := TSoundFile.Create(Url);
    try
      F.ConvertTo16bit;
      Channels := Max(1, F.Channels);
      Frames := F.DataSize div (2 * Channels);
      Block := Max(1, Round(F.Frequency / 60));
      Window := Max(1, Round(512 * F.Frequency / 44100));
      Blocks := (Frames + Block - 1) div Block;
      SetLength(Result, Blocks);
      Samples := F.Data;
      for B := 0 to Blocks - 1 do
      begin
        High_ := 0;
        Low_ := 0;
        for I := B * Block * Integer(Channels) to Min(Frames, B * Block + Window) * Integer(Channels) - 1 do
        begin
          V := Samples[I];
          if V > High_ then
            High_ := V;
          if V < Low_ then
            Low_ := V;
        end;
        { idSoundWorldLocal::FindAmplitude: atan of the samples' range over
          full scale, 1 at 45 degrees; the samples' own level, not scaled by
          the shader's volume (light_flicker_117 is -30 dB and lights its
          room fully) }
        Result[B] := ArcTan(Min(255, (High_ - Low_) * 127 div 32767) / 127) / (Pi / 4);
      end;
    finally
      F.Free;
    end;
  except
    on E: Exception do
    begin
      WritelnLog('Doom3World', 'Sound amplitude of "%s": %s', [Url, E.Message]);
      Result := nil;
    end;
  end;
  FSoundEnvelopes.AddOrSetValue(Url, Result);
end;

procedure TD3Game.SpawnLightSound(const E: TD3MapEntity);
var
  Snd: TCastleSound;
  Shader: TD3SoundShader;
  N, I: Integer;
begin
  N := FMap.FindLight(E.Name);
  if N < 0 then
    Exit;
  Snd := SoundFromShader(E.Value('s_shader'));
  { Doom 3 BFG plays a default sound for a missing one: its amplitude is 1
    (idSoundSample_XAudio2::GetAmplitude) }
  if (Snd = nil) and not (D3Fs.IsBfg and (E.Value('s_shader') <> '')) then
    Exit;
  Shader := Decls.SoundShader(E.Value('s_shader'));
  I := Length(FLightSounds);
  SetLength(FLightSounds, I + 1);
  FLightSounds[I].Light := N;
  FLightSounds[I].Source := N;
  FLightSounds[I].Looping := E.BoolValue('s_looping') or ((Shader <> nil) and Shader.Looping);
  if Snd <> nil then
    SetLightSoundEnvelope(I, Shader, Snd)
  else
    FLightSounds[I].Envelope := [1.0];
  FLightSounds[I].StartTime := LightSoundStart(I, (Shader <> nil) and Shader.Leadin);
  { waiting for a trigger: silent }
  if E.BoolValue('s_waitfortrigger') then
    FLightSounds[I].StartTime := 1E9;
end;

procedure TD3Game.LinkLightSounds;
var
  I, K, N, Own, Count, Linked: Integer;
  E, Target: TD3MapEntity;
  Snd: TD3LightSound;
begin
  Linked := 0;
  Count := Length(FLightSounds);
  for I := 0 to Count - 1 do
  begin
    Snd := FLightSounds[I];
    { one waiting for a trigger has no sound emitter yet }
    if (Snd.Source <> Snd.Light) or (Snd.StartTime > FTime) then
      Continue;
    E := FMap.Light(Snd.Light).Entity;
    if E = nil then
      Continue;
    for Target in TargetsOf(E) do
    begin
      N := FMap.FindLight(Target.Name);
      if (N < 0) or (N = Snd.Light) then
        Continue;
      { instead of the target's own }
      Own := -1;
      for K := 0 to High(FLightSounds) do
        if FLightSounds[K].Light = N then
          Own := K;
      if Own < 0 then
      begin
        Own := Length(FLightSounds);
        SetLength(FLightSounds, Own + 1);
      end;
      FLightSounds[Own] := Snd;
      FLightSounds[Own].Light := N;
      Inc(Linked);
    end;
  end;
  if Linked > 0 then
    WritelnLog('Doom3World', 'Lights with the sound of the lamp that targets them: %d', [Linked]);
end;

type
  { TCastleTransform.BoxCollision is protected: reached through a descendant }
  TCrushTransformAccess = class(TCastleTransform);

procedure TD3Game.UpdateMoverCrush;
const
  { the monster's box shrunk by this much (CGE units): a part grazing it
    doesn't crush it }
  Margin = 2;
var
  I, N: Integer;
  E: TD3MapEntity;
  T: TCastleTransform;
  M: TMatrix4;
  Mon: TD3Monster;
  Box: TBox3D;
begin
  if not FCrushersFound then
  begin
    FCrushersFound := True;
    N := 0;
    for E in FEntities.Values do
      if (Copy(E.ClassName_, 1, 5) = 'func_') and (E.FloatValue('damage', 0) > 0) and
         (E.Value('solid') <> '0') then
      begin
        T := TransformOf(E.Name);
        if T = nil then
          Continue;
        SetLength(FCrushers, N + 1);
        FCrushers[N].Entity := E;
        FCrushers[N].Transform := T;
        FCrushers[N].HasLast := False;
        FCrushers[N].Damage := Round(E.FloatValue('damage', 0));
        Inc(N);
      end;
    if N > 0 then
      WritelnLog('Doom3World', 'Movers that crush (a "damage" key): %d', [N]);
  end;
  for I := 0 to High(FCrushers) do
  begin
    T := FCrushers[I].Transform;
    M := T.WorldTransform;
    if FCrushers[I].HasLast and not TMatrix4.PerfectlyEquals(M, FCrushers[I].Last) and T.Exists then
      for Mon in FMonsters do
      begin
        { hidden monsters (contents 0 in Doom 3) don't block movers }
        if (Mon.State = msDead) or not Mon.Model.Holder.Exists then
          Continue;
        Box := Box3D(Mon.Position - Vector3(Mon.Radius - Margin, -Margin, Mon.Radius - Margin),
          Mon.Position + Vector3(Mon.Radius - Margin, Mon.Height - Margin, Mon.Radius - Margin));
        if T.Parent <> nil then
          Box := Box.Transform(T.Parent.WorldInverseTransform);
        { through a Pointer: a checked class cast (debug builds) refuses the
          access class }
        if TCrushTransformAccess(Pointer(T)).BoxCollision(Box, nil) then
        begin
          WritelnLog('Doom3World', 'Mover %s crushes %s (damage_moverCrush, %d)',
            [FCrushers[I].Entity.Name, Mon.Model.Entity.Name, FCrushers[I].Damage]);
          DamageMonster(Mon, FCrushers[I].Damage, 'damage_moverCrush', TVector3.Zero);
        end;
      end;
    FCrushers[I].Last := M;
    FCrushers[I].HasLast := True;
  end;
end;

procedure TD3Game.BreakLight(const E: TD3MapEntity; const Restoring: Boolean);
var
  I, K: Integer;
  Shader, Alt: TD3SoundShader;
  Snd: TCastleSound;
  AltName: String;
begin
  { idLight::BecomeBroken }
  FBrokenLights.Add(LowerCase(E.Name));
  I := FMap.FindLight(E.Name);
  if not Restoring then
  begin
    WritelnLog('Doom3World', 'Light %s breaks', [E.Name]);
    { SHADERPARM_MODE 1: the light's and its model's broken stages }
    if I >= 0 then
      FMap.SetLightParm(I, 7, 1);
    if EntityParms(E) <> nil then
      SetEntityParm(E, 7, 1);
    ActivateTargets(E, 0);
  end;
  { its sound: the shader's altSound (the break, then the broken loop),
    "snd_broken", or none; a sound driven light follows it }
  Shader := Decls.SoundShader(E.Value('s_shader'));
  AltName := '';
  if (Shader <> nil) and (Shader.AltSound <> '') then
    AltName := Shader.AltSound
  else
    AltName := E.Value('snd_broken');
  Alt := nil;
  Snd := nil;
  if AltName <> '' then
  begin
    Alt := Decls.SoundShader(AltName);
    Snd := SoundFromShader(AltName);
  end;
  if (not Restoring) and (AltName <> '') then
    PlaySoundAt(AltName, D3ToCge(EntityOriginNow(E)));
  for K := 0 to High(FLightSounds) do
    if (FLightSounds[K].Light = I) or ((I >= 0) and (FLightSounds[K].Source = I)) then
    begin
      if Snd <> nil then
      begin
        FLightSounds[K].Looping := (Alt <> nil) and Alt.Looping;
        SetLightSoundEnvelope(K, Alt, Snd);
      end else
      begin
        FLightSounds[K].Envelope := nil;
        FLightSounds[K].LoopStart := 0;
      end;
      FLightSounds[K].StartTime := LightSoundStart(K, (Alt <> nil) and Alt.Leadin);
    end;
end;

function D3SoundStartPoint(const Name: String; const Count: Integer): Integer;
var
  H: Cardinal;
  C: Integer;
begin
  if Count <= 0 then
    Exit(0);
  { FNV-1a }
  H := 2166136261;
  for C := 1 to Length(Name) do
    H := Cardinal((QWord(H xor Ord(Name[C])) * 16777619) and $FFFFFFFF);
  Result := H mod Cardinal(Count);
end;

procedure TD3Game.SetLightSoundEnvelope(const K: Integer; const Shader: TD3SoundShader;
  const Snd: TCastleSound);
var
  Lead, Loop: TD3Envelope;
  I: Integer;
begin
  FLightSounds[K].LoopStart := 0;
  { idSoundEmitterLocal::StartSound: a looping shader with a lead-in plays its
    first file once, then loops its second, both from the channel's start
    (light_broken_03: the break, then the buzz; a random one of the two
    before, delta1's da_light_914 lit its wall with the break's loudness,
    view 11; env CD3_LIGHT_LEADIN=0) }
  if FLightSounds[K].Looping and (Shader <> nil) and Shader.Leadin and
     (Shader.Files.Count > 1) and
     D3Fs.FileExists(Shader.Files[0]) and D3Fs.FileExists(Shader.Files[1]) and
     (GetEnvironmentVariable('CD3_LIGHT_LEADIN') <> '0') then
  begin
    Lead := SoundEnvelope(D3FsUrl(Shader.Files[0]));
    Loop := SoundEnvelope(D3FsUrl(Shader.Files[1]));
    if Length(Loop) > 0 then
    begin
      FLightSounds[K].Envelope := nil;
      SetLength(FLightSounds[K].Envelope, Length(Lead) + Length(Loop));
      for I := 0 to High(Lead) do
        FLightSounds[K].Envelope[I] := Lead[I];
      for I := 0 to High(Loop) do
        FLightSounds[K].Envelope[Length(Lead) + I] := Loop[I];
      FLightSounds[K].LoopStart := Length(Lead);
      Exit;
    end;
  end;
  FLightSounds[K].Envelope := SoundEnvelope(Snd.Url);
end;

function TD3Game.LightSoundStart(const K: Integer; const Leadin: Boolean): Single;
var
  Name: String;
begin
  Result := FTime;
  if (not FLightSounds[K].Looping) or Leadin or (Length(FLightSounds[K].Envelope) < 2) or
     (GetEnvironmentVariable('CD3_SOUND_RANDOM_START') = '0') then
    Exit;
  Name := '';
  if FMap.Light(FLightSounds[K].Source).Entity <> nil then
    Name := FMap.Light(FLightSounds[K].Source).Entity.Name;
  Result := FTime - D3SoundStartPoint(Name, Length(FLightSounds[K].Envelope)) / 60;
end;

procedure TD3Game.UpdateLightSounds;
var
  I: Integer;
  Index: Int64;
  Amplitude: Single;
begin
  for I := 0 to High(FLightSounds) do
  begin
    Amplitude := 0;
    if (Length(FLightSounds[I].Envelope) > 0) and (FTime >= FLightSounds[I].StartTime) then
    begin
      Index := Trunc((FTime - FLightSounds[I].StartTime) * 60);
      if FLightSounds[I].Looping and (Index >= FLightSounds[I].LoopStart) then
        Index := FLightSounds[I].LoopStart + (Index - FLightSounds[I].LoopStart) mod
          (Length(FLightSounds[I].Envelope) - FLightSounds[I].LoopStart);
      if Index < Length(FLightSounds[I].Envelope) then
        Amplitude := FLightSounds[I].Envelope[Index];
    end;
    FMap.SetLightSound(FLightSounds[I].Light, Amplitude);
  end;
end;

destructor TD3ScriptLight.Destroy;
begin
  FreeAndNil(Light);
  inherited;
end;

procedure TD3Game.SpawnScriptLight(const E: TD3MapEntity);
var
  SL: TD3ScriptLight;
  Radius: TVector3;
  R: Single;
begin
  SL := TD3ScriptLight.Create;
  SL.Entity := E;
  SL.Color := E.VectorValue('_color', Vector3(1, 1, 1));
  SL.Tint := Vector3(1, 1, 1);
  SL.On := not E.BoolValue('start_off');
  SL.Fade := 1;
  SL.Light := TCastlePointLight.Create(nil);
  SL.Light.Translation := D3ToCge(E.LightOrigin);
  { like the map's lights that aren't light volumes: a sphere fading to
    zero at the light's size (idLight's "light_radius", else "light") }
  SL.Light.RadiusFalloff := True;
  Radius := E.VectorValue('light_radius', TVector3.Zero);
  if Radius.IsZero then
    R := E.FloatValue('light', 300)
  else
    R := Max(Radius.X, Max(Radius.Y, Radius.Z));
  SetScriptLightRadius(SL, R);
  SetScriptLightShader(SL, E.Value('texture'));
  SL.VolumeRadius := R;
  SL.VolumeAt := SL.Light.Translation;
  SL.Volume := FMap.DynamicLightVolume(SL.Light, E.LightOrigin, R,
    FMap.PointLightProfile(E.Value('texture')));
  { its shader's images now that it is a light volume }
  if SL.Volume then
    SetScriptLightShader(SL, E.Value('texture'));
  FMap.Add(SL.Light);
  FScriptLights.Add(SL);
  ApplyScriptLight(SL);
  WritelnLog('Doom3World', 'Script spawned the light %s (%s, radius %.0f)', [E.Name, E.Value('texture'), R]);
end;

function TD3Game.ScriptLightOf(const AName: String): TD3ScriptLight;
begin
  for Result in FScriptLights do
    if SameText(Result.Entity.Name, AName) then
      Exit;
  Result := nil;
end;

procedure TD3Game.ApplyScriptLight(const SL: TD3ScriptLight);
begin
  SL.Light.Exists := SL.On and (SL.Fade > 0.001);
  { through its shader (a light volume's: flickers, tables over time) }
  FMap.SetDynamicLightColor(SL.Light,
    Vector3(SL.Color.X * SL.Tint.X, SL.Color.Y * SL.Tint.Y, SL.Color.Z * SL.Tint.Z),
    FMap.LightIntensity * SL.Fade);
end;

procedure TD3Game.SetScriptLightShader(const SL: TD3ScriptLight; const ShaderName: String);
var
  Shader: TD3Material;
begin
  SL.Tint := Vector3(1, 1, 1);
  { a light volume: the shader's images from the atlas, their colors in
    the shader (no tint) }
  if SL.Volume and FMap.SetDynamicLightImages(SL.Light, ShaderName) then
    Exit;
  if ShaderName = '' then
    Exit;
  Shader := Decls.Material(ShaderName);
  if (Shader <> nil) and Shader.Defined then
    SL.Tint := ProjectionTint(Shader.StageImage);
end;

procedure TD3Game.SetScriptLightRadius(const SL: TD3ScriptLight; const Radius: Single);
begin
  if SL.Volume then
  begin
    SL.VolumeRadius := Radius;
    FMap.MoveDynamicLightVolume(SL.Light, CgeToD3(SL.VolumeAt), Radius);
    Exit;
  end;
  SL.Light.Radius := Max(1, Radius);
  SL.Light.Attenuation := Vector3(1, 0, 2 / Sqr(SL.Light.Radius));
end;

{ idLight's script events on a script light; false for the others (bind,
  setOrigin, remove... go on like for other entities). }
function TD3Game.ScriptLightEvent(const SL: TD3ScriptLight; const N: String; const Args: TD3ValueArray;
  var EventResult: TD3Value): Boolean;

  function ArgF(const Index: Integer): Single;
  begin
    if Index <= High(Args) then
      Result := D3ValueToFloat(Args[Index])
    else
      Result := 0;
  end;

  procedure StartLightFade(const Target, Seconds: Single);
  begin
    SL.FadeFrom := SL.Fade;
    SL.FadeTo := Target;
    SL.FadeStart := FTime;
    SL.FadeTime := Seconds;
    if Seconds <= 0 then
      SL.Fade := Target;
  end;

begin
  Result := True;
  case N of
    { idLight::Hide / Show turn it off / on }
    'On', 'show':
      begin
        SL.On := True;
        SL.FadeTime := 0;
        SL.Fade := 1;
      end;
    'Off', 'hide':
      begin
        SL.On := False;
        SL.FadeTime := 0;
      end;
    'isHidden': EventResult := D3FloatValue(Ord(not SL.On));
    'fadeOutLight': StartLightFade(0, ArgF(0));
    'fadeInLight':
      begin
        { an off light comes on dark, then brightens }
        if not SL.On then
        begin
          SL.On := True;
          SL.Fade := 0;
        end;
        StartLightFade(1, ArgF(0));
      end;
    'setColor': SL.Color := Vector3(ArgF(0), ArgF(1), ArgF(2));
    'setShaderParm', 'setLightParm':
      if (Round(ArgF(0)) >= 0) and (Round(ArgF(0)) <= 2) then
        SL.Color.Data[Round(ArgF(0))] := ArgF(1);
    'setShader': SetScriptLightShader(SL, D3ValueToString(Args[0]));
    'setRadius': SetScriptLightRadius(SL, ArgF(0));
    'setRadiusXYZ': SetScriptLightRadius(SL, Max(ArgF(0), Max(ArgF(1), ArgF(2))));
    else
      Exit(False);
  end;
  ApplyScriptLight(SL);
end;

procedure TD3Game.UpdateScriptLights;
var
  SL: TD3ScriptLight;
  At: TVector3;
begin
  for SL in FScriptLights do
  begin
    { a light volume moved (bound to a mover, setOrigin): its matrix }
    if SL.Volume and (SL.Light.Parent <> nil) then
    begin
      At := SL.Light.WorldTranslation;
      if not TVector3.PerfectlyEquals(At, SL.VolumeAt) then
      begin
        SL.VolumeAt := At;
        FMap.MoveDynamicLightVolume(SL.Light, CgeToD3(At), SL.VolumeRadius);
      end;
    end;
    if SL.FadeTime > 0 then
    begin
      SL.Fade := SL.FadeFrom + (SL.FadeTo - SL.FadeFrom) * EnsureRange((FTime - SL.FadeStart) / SL.FadeTime, 0, 1);
      if FTime >= SL.FadeStart + SL.FadeTime then
        SL.FadeTime := 0;
      ApplyScriptLight(SL);
    end;
  end;
end;

procedure TD3Game.NoteShakes(const ShaderName: String; const Position: TVector3; const Duration: Single);
var
  Shader: TD3SoundShader;
  N: Integer;
begin
  { idSoundWorld::CurrentShakeAmplitudeForPosition: the shaking sounds
    playing near the listener }
  Shader := Decls.SoundShader(ShaderName);
  if (Shader = nil) or (Shader.Shakes <= 0) then
    Exit;
  N := Length(FShakes);
  SetLength(FShakes, N + 1);
  FShakes[N].Position := Position;
  FShakes[N].Amplitude := Shader.Shakes;
  FShakes[N].Radius := Max(Shader.MinDistance + 1, Shader.MaxDistance) * 39.37;
  if Duration > 0 then
    FShakes[N].EndTime := FTime + Duration
  else
    FShakes[N].EndTime := FTime + 1;
end;

procedure TD3Game.UpdateShakes;
var
  I, N: Integer;
  Amp, D: Single;
begin
  { idPlayerView::CalculateShake: random angles up to the amplitude }
  Amp := 0;
  N := 0;
  for I := 0 to High(FShakes) do
    if FTime < FShakes[I].EndTime then
    begin
      D := (FShakes[I].Position - FPlayerEye).Length;
      if D < FShakes[I].Radius then
        Amp := Amp + FShakes[I].Amplitude * (1 - D / FShakes[I].Radius);
      FShakes[N] := FShakes[I];
      Inc(N);
    end;
  SetLength(FShakes, N);
  if Amp > 0 then
    FShakeAngles := Vector3(Random * 2 - 1, Random * 2 - 1, Random * 2 - 1) * Amp
  else
    FShakeAngles := TVector3.Zero;
end;

{ Sound occlusion through portals --------------------------------------------- }

procedure TD3Game.UpdateSoundPortalDistances(const Listener: TVector3);
const
  { idSoundSystemLocal::s_doorDistanceAdd }
  DoorDistanceAdd = 150;
var
  Portals: TD3PortalVisibility;
  ListenerArea, P, Q, A, Side, Best: Integer;
  Done: array of Boolean;
  D: Single;

  function DoorAdd(const Portal: Integer): Single;
  begin
    if Portals.PortalClosed[Portal] then
      Result := DoorDistanceAdd
    else
      Result := 0;
  end;

begin
  { the shortest way from the listener to each portal, crossing it
    (idSoundWorldLocal::ResolveOrigin's search through the portals, a
    closed one adding distance), once per frame for all the sources:
    Dijkstra over the portals, two of them joined when they share an area }
  Portals := FMap.Portals;
  FSoundDistListener := Listener;
  FSoundDistTime := FTime;
  FSoundDistValid := True;
  SetLength(FSoundPortalDist, Portals.PortalCount);
  SetLength(FSoundPortalFirst, Portals.PortalCount);
  for P := 0 to High(FSoundPortalDist) do
  begin
    FSoundPortalDist[P] := MaxSingle;
    FSoundPortalFirst[P] := -1;
  end;
  if Length(FAreaPortals) <> Portals.AreaCount then
  begin
    SetLength(FAreaPortals, Portals.AreaCount);
    for A := 0 to High(FAreaPortals) do
      FAreaPortals[A] := nil;
    for P := 0 to Portals.PortalCount - 1 do
      for Side := 0 to 1 do
      begin
        A := Portals.PortalArea(P, Side);
        if (A >= 0) and (A < Length(FAreaPortals)) then
          FAreaPortals[A] := Concat(FAreaPortals[A], [P]);
      end;
  end;
  ListenerArea := FMap.AreaAt(Listener);
  if (ListenerArea < 0) or (ListenerArea >= Length(FAreaPortals)) then
    Exit;
  for P in FAreaPortals[ListenerArea] do
  begin
    FSoundPortalDist[P] := (Portals.PortalCenter(P) - Listener).Length + DoorAdd(P);
    FSoundPortalFirst[P] := P;
  end;
  SetLength(Done, Portals.PortalCount);
  for P := 0 to High(Done) do
    Done[P] := False;
  repeat
    Best := -1;
    for P := 0 to High(FSoundPortalDist) do
      if not Done[P] and (FSoundPortalDist[P] < MaxSingle) and
         ((Best < 0) or (FSoundPortalDist[P] < FSoundPortalDist[Best])) then
        Best := P;
    if Best < 0 then
      Break;
    Done[Best] := True;
    { on to the portals of both its areas }
    for Side := 0 to 1 do
    begin
      A := Portals.PortalArea(Best, Side);
      if (A < 0) or (A >= Length(FAreaPortals)) then
        Continue;
      for Q in FAreaPortals[A] do
        if not Done[Q] then
        begin
          D := FSoundPortalDist[Best] + (Portals.PortalCenter(Q) - Portals.PortalCenter(Best)).Length + DoorAdd(Q);
          if D < FSoundPortalDist[Q] then
          begin
            FSoundPortalDist[Q] := D;
            FSoundPortalFirst[Q] := FSoundPortalFirst[Best];
          end;
        end;
    end;
  until False;
end;

function TD3Game.SoundPathDistance(const Source, Listener: TVector3): Single;
var
  FirstPortal: Integer;
begin
  Result := SoundPathDistance(Source, Listener, FirstPortal);
end;

function TD3Game.SoundPathDistance(const Source, Listener: TVector3; out FirstPortal: Integer): Single;
var
  SrcArea, ListenerArea, P: Integer;
  D: Single;
begin
  FirstPortal := -1;
  Result := (Source - Listener).Length;
  if FMap.Portals = nil then
    Exit;
  SrcArea := FMap.AreaAt(Source);
  ListenerArea := FMap.AreaAt(Listener);
  if (SrcArea < 0) or (ListenerArea < 0) or (SrcArea = ListenerArea) then
    Exit;
  { the portal distances: again when the listener moved or a frame went by
    (doors) }
  if not FSoundDistValid or (FSoundDistTime <> FTime) or
     not TVector3.PerfectlyEquals(FSoundDistListener, Listener) then
    UpdateSoundPortalDistances(Listener);
  Result := MaxSingle;
  if SrcArea < Length(FAreaPortals) then
    for P in FAreaPortals[SrcArea] do
      if FSoundPortalDist[P] < MaxSingle then
      begin
        D := (Source - FMap.Portals.PortalCenter(P)).Length + FSoundPortalDist[P];
        if D < Result then
        begin
          Result := D;
          FirstPortal := FSoundPortalFirst[P];
        end;
      end;
end;

function TD3Game.ResolveSoundOrigin(const Home, Listener: TVector3; out FirstPortal: Integer;
  out Path: Single): TVector3;
var
  Near: Single;
  ToPortal, ToHome, Dir: TVector3;
begin
  if SoundPortalDirection < 0 then
    SoundPortalDirection := Ord(GetEnvironmentVariable('CD3_SOUND_PORTAL_DIRECTION') <> '0');
  Result := Home;
  Path := SoundPathDistance(Home, Listener, FirstPortal);
  if (SoundPortalDirection <> 1) or (FirstPortal < 0) or (Path >= MaxSingle / 2) then
  begin
    FirstPortal := -1;
    Exit;
  end;
  ToPortal := FMap.Portals.PortalCenter(FirstPortal) - Listener;
  ToHome := Home - Listener;
  { in the doorway the portal's direction means little: towards the
    sound itself within 64 of the portal }
  Near := EnsureRange(ToPortal.Length / 64, 0, 1);
  if ToPortal.Length > 0.01 then
    ToPortal := ToPortal.Normalize;
  if ToHome.Length > 0.01 then
    ToHome := ToHome.Normalize;
  Dir := ToHome * (1 - Near) + ToPortal * Near;
  if Dir.Length > 0.01 then
    Result := Listener + Dir.Normalize * Path
  else
    FirstPortal := -1;
end;

procedure TD3Game.PlaceSpeaker(const S: TD3Speaker);
var
  Path: Single;
  First: Integer;
  Target: TVector3;
begin
  if (S.Transform = nil) or (S.Source = nil) or not S.Source.Spatial then
    Exit;
  { moved by something else (a binding): that is where it is now }
  if not TVector3.PerfectlyEquals(S.Transform.Translation, S.Placed) then
    S.Home := S.Transform.Translation;
  Target := ResolveSoundOrigin(S.Home, FPlayerEye, First, Path);
  if (First >= 0) and (S.HeardPortal <> First) and (FSoundPortalLogged < 5) and
     (S.Source.Sound <> nil) then
  begin
    Inc(FSoundPortalLogged);
    WritelnLog('Doom3World', 'Sound: %s is heard through portal %d (%.0f units by the portals, %.0f straight)',
      [S.Entity.Name, First, (Target - FPlayerEye).Length, (S.Home - FPlayerEye).Length]);
  end;
  S.HeardPortal := First;
  S.Transform.Translation := Target;
  S.Placed := Target;
end;

function TD3Game.NewSoundAnchor(const Master: TCastleTransform; const Home: TVector3;
  const SoundName: String): TD3SoundAnchor;
begin
  if Master <> nil then
  begin
    { rides with the entity; freed with it }
    Result := TD3SoundAnchor.Create(Master);
    Master.Add(Result);
  end else
  begin
    Result := TD3SoundAnchor.Create(nil);
    Result.Fixed := True;
    Result.Home := Home;
    Result.Translation := Home;
    FMap.Add(Result);
    FSoundTransforms.Add(Result);
  end;
  Result.Pickable := False;
  Result.Collides := False;
  Result.HeardPortal := -1;
  Result.SoundName := SoundName;
end;

function TD3Game.SoundSourceHome(const Source: TCastleSoundSource): TVector3;
var
  A: TD3SoundAnchor;
begin
  if Source.Parent is TD3SoundAnchor then
  begin
    A := TD3SoundAnchor(Source.Parent);
    if A.Fixed or (A.Parent = nil) then
      Result := A.Home
    else
      Result := A.Parent.WorldTranslation;
  end else
    Result := Source.Parent.WorldTranslation;
end;

procedure TD3Game.UpdateSoundAnchor(const Source: TCastleSoundSource);
var
  A: TD3SoundAnchor;
  Home, Target, Local: TVector3;
  First: Integer;
  Path, Direct: Single;
begin
  if (Source = nil) or not (Source.Parent is TD3SoundAnchor) or not Source.Spatial then
    Exit;
  A := TD3SoundAnchor(Source.Parent);
  if A.Parent = nil then
    Exit;
  Home := SoundSourceHome(Source);
  Target := ResolveSoundOrigin(Home, FPlayerEye, First, Path);
  if A.Fixed then
    Local := Target
  else
  if First >= 0 then
    Local := A.Parent.WorldToLocal(Target)
  else
    Local := TVector3.Zero;
  if not TVector3.PerfectlyEquals(A.Translation, Local) then
    A.Translation := Local;
  if (First >= 0) and (A.HeardPortal <> First) and (FSoundAnchorLogged < 5) then
  begin
    Inc(FSoundAnchorLogged);
    WritelnLog('Doom3World', 'Sound: %s is heard through portal %d (%.0f units by the portals, %.0f straight)',
      [A.SoundName, First, Path, (Home - FPlayerEye).Length]);
  end;
  A.HeardPortal := First;
  Direct := Max(1, (Home - FPlayerEye).Length);
  if Path >= MaxSingle / 2 then
    Source.Volume := 0
  else
  if First >= 0 then
    { as far away as its way through the portals: the sound engine's
      own falloff }
    Source.Volume := 1
  else
    Source.Volume := EnsureRange(Direct / Max(Direct, Path), 0, 1);
end;

procedure TD3Game.OccludeSoundSource(const Source: TCastleSoundSource; const MaxDistance: Single;
  const Sound: TCastleSound; const Speaker: TD3Speaker);
var
  Pos: TVector3;
  Direct, Path, Near: Single;
begin
  if (Source = nil) or (Source.Parent = nil) or
     not (Source.Spatial or ((Sound <> nil) and (Sound.Channels > 1))) then
    Exit;
  { the volume by the path through the portals instead of the straight
    line (Doom 3 plays it from the portal it comes through) }
  if Speaker <> nil then
    Pos := Speaker.Home
  else
    Pos := Source.Parent.WorldTranslation;
  Direct := Max(1, (Pos - FPlayerEye).Length);
  Path := SoundPathDistance(Pos, FPlayerEye);
  if Path >= MaxSingle / 2 then
    Source.Volume := 0
  else
  if (MaxDistance > 0) and (Path >= MaxDistance) then
    Source.Volume := 0
  else
  if (Sound <> nil) and (Sound.Channels > 1) and (MaxDistance > 0) then
  begin
    { a stereo file: OpenAL plays it without position, so without its
      distance falloff either (the ambience speakers' soundscapes were
      heard all over the map); Doom 3 fades it from its min to its max
      distance }
    Near := Min(Sound.ReferenceDistance, MaxDistance * 0.99);
    if Path <= Near then
      Source.Volume := 1
    else
      Source.Volume := EnsureRange(1 - (Path - Near) / (MaxDistance - Near), 0, 1);
  end else
  if (Speaker <> nil) and (Speaker.HeardPortal >= 0) then
    { placed as far away as its way through the portals: the sound
      engine's own falloff }
    Source.Volume := 1
  else
    Source.Volume := EnsureRange(Direct / Max(Direct, Path), 0, 1);
end;

procedure TD3Game.UpdateSoundOcclusion;
var
  S: TD3Speaker;
  M: TD3Mover;
  Src: TCastleSoundSource;
  T: TCastleTransform;
  B: TCastleBehavior;
begin
  if not SoundOcclusion or (FMap = nil) or (FMap.Portals = nil) then
    Exit;
  { a few times a second }
  if FTime < FSoundOcclusionTime then
    Exit;
  FSoundOcclusionTime := FTime + 0.1;
  for S in FSpeakers do
  begin
    if S.Global then
      { no falloff }
    else
    begin
      PlaceSpeaker(S);
      if S.Sound <> nil then
        OccludeSoundSource(S.Source, S.Sound.MaxDistance, S.Sound, S)
      else
        OccludeSoundSource(S.Source, 0, nil, S);
    end;
    { fadeSound }
    if (S.Source <> nil) and S.Faded then
      S.Source.Volume := S.Source.Volume * S.FadeFactor(FTime);
    { a looping speaker out of hearing stops (it would hold a sound source
      at volume 0: Mars City 1 had 63 playing), and starts again in reach }
    if S.Looping and S.On and (S.Source <> nil) then
    begin
      if S.Source.Volume <= 0 then
        S.Source.Sound := nil
      else
      if S.Source.Sound = nil then
        S.Source.Sound := S.Sound;
      { a silent one doesn't exist meanwhile: CGE walks every existing
        transform every frame (hundreds of speakers) }
      if (S.Transform <> nil) and not S.DemonicOff then
        S.Transform.Exists := S.Source.Sound <> nil;
    end;
  end;
  for M in FMovers do
    UpdateSoundAnchor(M.Sounds);
  for Src in FSoundSources.Values do
    if Src.Parent is TD3SoundAnchor then
      UpdateSoundAnchor(Src)
    else
      OccludeSoundSource(Src, 0);
  for T in FSoundTransforms do
  begin
    B := T.FindBehavior(TCastleSoundSource);
    if B = nil then
      Continue;
    if T is TD3SoundAnchor then
      UpdateSoundAnchor(TCastleSoundSource(B))
    else
      OccludeSoundSource(TCastleSoundSource(B), 0);
  end;
end;

{ A brush entity's world bounds: its scene's, else (only invisible surfaces,
  like some doors of the full game) its model bounds, else its collision
  model's (idDoor uses the clip model's bounds); empty when none. }
function TD3Game.MoverBounds(const B: TD3BrushEntity): TBox3D;
var
  Cm: TD3CollisionModel;
  V: TVector3;
  I: Integer;
  Local: TBox3D;
begin
  Result := B.Scene.BoundingBox;
  if not Result.IsEmpty then
    Exit;
  Local := TBox3D.Empty;
  if (B.LocalMin.X <= B.LocalMax.X) and (B.LocalMin.Y <= B.LocalMax.Y) and (B.LocalMin.Z <= B.LocalMax.Z) then
  begin
    Local.Include(D3ToCge(B.LocalMin));
    Local.Include(D3ToCge(B.LocalMax));
  end else
  if FMap.Collision <> nil then
  begin
    Cm := FMap.Collision.FindModel(B.Entity.Value('model', B.Entity.Name));
    if Cm = nil then
      Cm := FMap.Collision.FindModel(B.Entity.Name);
    if Cm <> nil then
    begin
      for V in Cm.Vertices do
        Local.Include(D3ToCge(V));
      for I := 0 to High(Cm.Brushes) do
      begin
        Local.Include(D3ToCge(Cm.Brushes[I].Mins));
        Local.Include(D3ToCge(Cm.Brushes[I].Maxs));
      end;
    end;
  end;
  if not Local.IsEmpty then
    Result := Local.Transform(B.Scene.Transform);
end;

{ func_elevator ------------------------------------------------------------- }

procedure TD3Game.SpawnElevator(const B: TD3BrushEntity);
var
  E: TD3MapEntity;
  El: TD3Elevator;
  I, N: Integer;
  Key: String;
begin
  { idElevator::Spawn }
  E := B.Entity;
  El := TD3Elevator.Create;
  El.Entity := E;
  El.PendingFloor := E.IntValue('floor', 1);
  El.RetryAt := -1;
  El.ArriveAt := -1;
  El.ReturnAt := -1;
  El.LastTouch := -10;
  for I := 0 to E.Pairs.Count - 1 do
  begin
    Key := LowerCase(E.Pairs.Names[I]);
    if Copy(Key, 1, 9) <> 'floorpos_' then
      Continue;
    N := Length(El.Floors);
    SetLength(El.Floors, N + 1);
    El.Floors[N].Floor := StrToIntDef(Copy(Key, 10, MaxInt), 0);
    El.Floors[N].Door := E.Value('floorDoor_' + IntToStr(El.Floors[N].Floor));
    El.Floors[N].Pos := E.VectorValue(E.Pairs.Names[I], E.Origin);
  end;
  FElevators.Add(El);
  WritelnLog('Doom3World', 'Elevator %s: %d floors, at floor %d', [E.Name, Length(El.Floors), El.PendingFloor]);
end;

function TD3Game.ElevatorOf(const E: TD3MapEntity): TD3Elevator;
begin
  for Result in FElevators do
    if Result.Entity = E then
      Exit;
  Result := nil;
end;

function TD3Game.DoorRequirementMet(const Door: TD3Mover): Boolean;
var
  I: Integer;
begin
  { idGameLocal::RequirementMet: the player carries the item (by inv_name) }
  if (Door.Requires = '') or (Door.State <> dsClosed) then
    Exit(True);
  I := FCarried.IndexOf(D3LangString(Door.Requires));
  Result := I >= 0;
  if Result and Door.RemoveItem then
  begin
    WritelnLog('Doom3World', 'Door %s takes %s', [Door.Brush.Entity.Name, FCarried[I]]);
    FCarried.Delete(I);
    Door.Requires := '';
  end;
end;

function TD3Game.DoorMover(const Name: String): TD3Mover;
begin
  if Name <> '' then
    for Result in FMovers do
      if (Result.Kind = mkDoor) and SameText(Result.Brush.Entity.Name, Name) then
        Exit;
  Result := nil;
end;

procedure TD3Game.ElevatorDoors(const El: TD3Elevator; const Open, Enable, Close, Disable: Boolean);
var
  Door: TD3Mover;
  I: Integer;
begin
  { the inner door, then the floor doors: Open / Enable act on the current
    floor's (OpenFloorDoor, EnableProperDoors), Close / Disable on all
    (CloseAllDoors, DisableAllDoors) }
  Door := DoorMover(El.Entity.Value('innerdoor'));
  if Door <> nil then
  begin
    if Open then
      OpenTeam(Door);
    if Close then
      CloseTeam(Door);
    if Enable then
      Door.Disabled := False;
    if Disable then
      Door.Disabled := True;
  end;
  for I := 0 to High(El.Floors) do
  begin
    Door := DoorMover(El.Floors[I].Door);
    if Door = nil then
      Continue;
    if Open and (El.Floors[I].Floor = El.CurrentFloor) then
      OpenTeam(Door);
    if Close then
      CloseTeam(Door);
    if Enable and (El.Floors[I].Floor = El.CurrentFloor) then
      Door.Disabled := False;
    if Disable then
      Door.Disabled := True;
  end;
end;

procedure TD3Game.ElevatorGuiState(const El: TD3Elevator; const Key, Value: String);
var
  S: TD3GuiSurface;
  I: Integer;
  Names: TStringList;
begin
  { idMover::SetGuiStates: its own GUIs and the "guiTarget" entities' }
  Names := TStringList.Create;
  try
    Names.CaseSensitive := False;
    Names.Add(El.Entity.Name);
    for I := 0 to El.Entity.Pairs.Count - 1 do
      if Copy(LowerCase(El.Entity.Pairs.Names[I]), 1, 9) = 'guitarget' then
        Names.Add(El.Entity.Pairs.ValueFromIndex[I]);
    for S in FMap.GuiSurfaces do
      if Names.IndexOf(S.EntityName) >= 0 then
        S.Gui.SetState(Key, Value);
  finally
    Names.Free;
  end;
end;

procedure TD3Game.ElevatorGotoFloor(const El: TD3Elevator; const Floor: Integer);
var
  Door: TD3Mover;
begin
  { idElevator::Event_GotoFloor: wait for an open inner door, close the
    doors, then move once they are shut (UpdateElevators) }
  if El.FloorIndex(Floor) < 0 then
    Exit;
  Door := DoorMover(El.Entity.Value('innerdoor'));
  if (Door <> nil) and (Door.State <> dsClosed) and (El.State <> esInit) then
  begin
    El.RetryFloor := Floor;
    El.RetryAt := FTime + 0.5;
    Exit;
  end;
  ElevatorDoors(El, False, False, True, True);
  El.State := esWaitingOnDoors;
  El.PendingFloor := Floor;
end;

procedure TD3Game.ElevatorChangeFloor(const El: TD3Elevator; const Floor: Integer);
var
  Door: TD3Mover;
begin
  if El.ControlsDisabled then
    Exit;
  WritelnLog('Doom3World', 'Elevator %s: changefloor %d (at %d)', [El.Entity.Name, Floor, El.CurrentFloor]);
  if Floor = El.CurrentFloor then
    { open the current floor's and the inner doors }
    ElevatorDoors(El, True, False, False, False)
  else
  begin
    Door := DoorMover(El.Entity.Value('innerdoor'));
    if (Door <> nil) and (Door.State <> dsClosed) then
    begin
      El.RetryFloor := Floor;
      El.RetryAt := FTime + 0.5;
    end else
      ElevatorGotoFloor(El, Floor);
  end;
end;

procedure TD3Game.UpdateElevators;
var
  El: TD3Elevator;
  Door, Other: TD3Mover;
  M: TD3ScriptMover;
  B: TD3BrushEntity;
  I: Integer;
begin
  for El in FElevators do
  begin
    B := FMap.FindBrush(El.Entity.Name);
    if B = nil then
      Continue;
    Door := DoorMover(El.Entity.Value('innerdoor'));
    if El.State = esInit then
    begin
      { idElevator::Think's INIT: the inner door rides with it (its sounds
        off), it goes to its "floor" }
      if Door <> nil then
        for Other in FMovers do
          if (Other = Door) or ((Door.Team <> '') and (Other.Kind = mkDoor) and (Other.Team = Door.Team)) then
          begin
            { the whole team (both halves) }
            Other.Master := B.Scene;
            Other.MasterStart := B.Scene.Translation;
            Other.SoundOpen := nil;
            Other.SoundClose := nil;
          end;
      ElevatorGotoFloor(El, El.PendingFloor);
      ElevatorDoors(El, False, False, False, True);
      ElevatorGuiState(El, 'movestate', Iff(El.PendingFloor = 1, '1', '2'));
    end;
    { posted events }
    if (El.RetryAt >= 0) and (FTime >= El.RetryAt) then
    begin
      El.RetryAt := -1;
      ElevatorGotoFloor(El, El.RetryFloor);
    end;
    if (El.ReturnAt >= 0) and (FTime >= El.ReturnAt) then
    begin
      El.ReturnAt := -1;
      ElevatorGotoFloor(El, El.Entity.IntValue('returnFloor', 0));
    end;
    { "trigger": the player standing on it calls it to "triggerFloor"
      (Event_Touch, at most every 2 s) }
    if El.Entity.BoolValue('trigger') and (El.State = esIdle) and (FTime >= El.LastTouch + 2) and
       not PlayerDead and B.Scene.BoundingBox.Grow(8).Contains(PlayerFeet) then
    begin
      El.LastTouch := FTime;
      if El.Entity.IntValue('triggerFloor', 0) <> El.CurrentFloor then
      begin
        El.RetryFloor := El.Entity.IntValue('triggerFloor', 0);
        El.RetryAt := FTime + 0.25;
      end;
    end;
    case El.State of
      esWaitingOnDoors:
        if (Door = nil) or (Door.State = dsClosed) then
        begin
          { idMover::MoveToPos + idElevator::BeginMove }
          El.LastFloor := El.CurrentFloor;
          El.CurrentFloor := El.PendingFloor;
          I := El.FloorIndex(El.CurrentFloor);
          M := ScriptMover(EntityHandle(El.Entity));
          if (I >= 0) and (M <> nil) then
          begin
            M.MoveFrom := M.Origin;
            M.MoveTo := El.Floors[I].Pos;
            M.MoveStart := FTime;
            if M.MoveSpeed > 0 then
              M.MoveDuration := (M.MoveTo - M.MoveFrom).Length / M.MoveSpeed
            else
              M.MoveDuration := M.MoveTime;
            { already there (its "floor" at the start): no wait }
            if (M.MoveTo - M.MoveFrom).Length < 0.01 then
              M.MoveDuration := 0;
            M.Moving := True;
            El.ControlsDisabled := True;
            ElevatorGuiState(El, 'movestate', Iff(El.CurrentFloor = 1, '4', '3'));
            WritelnLog('Doom3World', 'Elevator %s moves to floor %d', [El.Entity.Name, El.CurrentFloor]);
          end;
          El.State := esMoving;
        end;
      esMoving:
        begin
          M := ScriptMover(EntityHandle(El.Entity));
          if (M = nil) or not M.Moving then
          begin
            { idElevator::DoneMoving }
            El.State := esIdle;
            ElevatorDoors(El, False, True, False, False);
            ElevatorGuiState(El, 'floor', IntToStr(El.CurrentFloor));
            if El.Entity.IntValue('pauseOnFloor', -1) = El.CurrentFloor then
              El.ArriveAt := FTime + El.Entity.FloatValue('pauseTime', 0)
            else
              El.ArriveAt := FTime;
          end;
        end;
      else ;
    end;
    if (El.ArriveAt >= 0) and (FTime >= El.ArriveAt) then
    begin
      { idElevator::Event_PostFloorArrival }
      El.ArriveAt := -1;
      ElevatorDoors(El, True, False, False, False);
      ElevatorGuiState(El, 'movestate', Iff(El.CurrentFloor = 1, '1', '2'));
      El.ControlsDisabled := False;
      WritelnLog('Doom3World', 'Elevator %s at floor %d', [El.Entity.Name, El.CurrentFloor]);
      if (El.Entity.FloatValue('returnTime', 0) > 0) and (El.Entity.IntValue('returnFloor', 0) <> El.CurrentFloor) then
        El.ReturnAt := FTime + El.Entity.FloatValue('returnTime', 0);
    end;
  end;
end;

procedure TD3Game.JoinDoorTeams;
var
  M, Other: TD3Mover;
begin
  for M in FMovers do
    if (M.Kind = mkDoor) and (M.Team <> '') and (M.Locked or M.Toggle) then
      for Other in FMovers do
        if (Other.Kind = mkDoor) and (Other.Team = M.Team) then
        begin
          if M.Locked and not Other.Locked then
          begin
            Other.Locked := True;
            Other.LockKind := M.LockKind;
          end;
          if M.Toggle and not M.NoTouch then
            Other.Toggle := True;
        end;
end;

procedure TD3Game.SpawnMover(const B: TD3BrushEntity);
var
  E: TD3MapEntity;
  M: TD3Mover;
  MoverAnchor: TD3SoundAnchor;
  Cls: String;
  MoveAngle: Single;
  Dir, Size: TVector3;
  TriggerSize: Single;
  Box: TBox3D;
  Portal: Integer;
begin
  E := B.Entity;
  Cls := LowerCase(E.ClassName_);
  if Cls = 'func_door' then
  begin
    M := TD3Mover.Create;
    M.Brush := B;
    M.Kind := mkDoor;
    M.ClosedPos := B.Scene.Translation;
    MoveAngle := E.FloatValue('movedir', E.FloatValue('angle', 0));
    if Abs(MoveAngle + 1) < 0.01 then
      Dir := Vector3(0, 0, 1) { up }
    else
    if Abs(MoveAngle + 2) < 0.01 then
      Dir := Vector3(0, 0, -1) { down }
    else
      Dir := Vector3(Cos(DegToRad(MoveAngle)), Sin(DegToRad(MoveAngle)), 0);
    { like idDoor: the size of the door's world bounds along the move
      direction (doors are often rotated: "rotation" on 137 of the demo's
      155 doors), minus "lip" }
    Box := MoverBounds(B);
    if Box.IsEmpty then
    begin
      WritelnWarning('Doom3World', 'Door %s has no bounds (no visible or collision geometry): not a mover', [E.Name]);
      M.Free;
      Exit;
    end;
    Size := CgeToD3(Box.Size);
    Size := Vector3(Abs(Size.X), Abs(Size.Y), Abs(Size.Z));
    M.Distance := Abs(Dir.X) * Size.X + Abs(Dir.Y) * Size.Y + Abs(Dir.Z) * Size.Z -
      E.FloatValue('lip', 8);
    M.MoveDir := D3ToCge(Dir);
    { defaults of Doom 3's func_door entityDef (used when the data has none) }
    M.Speed := E.FloatValue('speed', 100);
    if E.HasKey('time') and (E.FloatValue('time') > 0) then
      M.Speed := Max(1, M.Distance) / E.FloatValue('time');
    M.Wait := E.FloatValue('wait', 3);
    M.LockKind := E.IntValue('locked', 0);
    M.Locked := M.LockKind <> 0;
    M.Toggle := E.BoolValue('toggle');
    M.Continuous := E.BoolValue('continuous');
    M.ActivateAt := -1;
    if M.Continuous then
      M.ActivateAt := FTime + E.FloatValue('delay', 0);
    if E.BoolValue('start_open') then
    begin
      { idDoor::Event_StartOpen: positions 1 and 2 swapped }
      M.StartOpen := True;
      M.ClosedPos := M.ClosedPos + M.MoveDir * M.Distance;
      M.MoveDir := -M.MoveDir;
      B.Scene.Translation := M.ClosedPos;
    end;
    M.Requires := E.Value('requires');
    M.RemoveItem := E.IntValue('removeItem', 0) <> 0;
    M.NoTouch := E.BoolValue('no_touch');
    M.Team := LowerCase(E.Value('team'));
    { Doom 3 doors open when you enter a trigger around them }
    TriggerSize := E.FloatValue('triggersize', 60);
    M.TriggerBox := Box.Grow(TriggerSize);
    M.TriggerBoxBase := M.TriggerBox;
    M.SoundOpen := SoundFromShader(E.Value('snd_open'));
    M.SoundClose := SoundFromShader(E.Value('snd_close'));
    if (M.SoundOpen <> nil) or (M.SoundClose <> nil) then
    begin
      MoverAnchor := NewSoundAnchor(B.Scene, TVector3.Zero, B.Entity.Name);
      M.Sounds := TCastleSoundSource.Create(MoverAnchor);
      M.Sounds.Spatial := True;
      MoverAnchor.AddBehavior(M.Sounds);
    end;
    if FMap.Portals <> nil then
    begin
      { idDoor: idRenderWorld::FindPortal of its bounds (the clip model's,
        grown by CM_BOX_EPSILON): the first portal whose bounds touch
        them, only one (env CD3_DOOR_PORTALS=all: every portal whose
        center is within 16, the old way) }
      if GetEnvironmentVariable('CD3_DOOR_PORTALS') = 'all' then
        M.Portals := FMap.Portals.PortalsInBox(Box.Grow(16))
      else
      begin
        Portal := FMap.Portals.FindPortal(Box.Grow(1));
        if Portal >= 0 then
          M.Portals := [Portal]
        else
          M.Portals := nil;
      end;
    end;
    FMovers.Add(M);
  end else
  if Cls = 'func_elevator' then
    SpawnElevator(B)
  else
  if (Cls = 'func_plat') or (E.Value('spawnclass') = 'idPlat') then
    SpawnPlat(B)
  else
  if Cls = 'func_bobbing' then
  begin
    { idBobber::Spawn: "speed" seconds (a half cycle), "height", "phase",
      x_axis / y_axis (else up) }
    M := TD3Mover.Create;
    M.Brush := B;
    M.Kind := mkBobbing;
    M.BasePos := B.Scene.Translation;
    M.Duration := E.FloatValue('speed', 4) * 0.5;
    M.Phase := E.FloatValue('phase', 0);
    Size := TVector3.Zero;
    if E.BoolValue('x_axis') then
      Size.X := E.FloatValue('height', 32)
    else
    if E.BoolValue('y_axis') then
      Size.Y := E.FloatValue('height', 32)
    else
      Size.Z := E.FloatValue('height', 32);
    M.BobDelta := Size * 2;
    FMovers.Add(M);
  end else
  if Cls = 'func_pendulum' then
  begin
    { idPendulum::Spawn: swings "speed" degrees, its frequency from "freq"
      or its length below the pivot (the origin): sqrt(g / (3 * length)) }
    M := TD3Mover.Create;
    M.Brush := B;
    M.Kind := mkPendulum;
    M.BaseRotation := B.Scene.Rotation;
    { no "rotation": a zero axis would make the quaternion NaN }
    if M.BaseRotation.XYZ.IsZero then
      M.BaseRotation := Vector4(0, 1, 0, 0);
    M.SwingSpeed := E.FloatValue('speed', 30) * 2;
    M.Phase := E.FloatValue('phase', 0);
    if E.HasKey('freq') and (E.FloatValue('freq') > 0) then
      MoveAngle := E.FloatValue('freq')
    else
      MoveAngle := 1 / (2 * Pi) * Sqrt(1066 / (3 * Max(8, Abs(B.LocalMin.Z))));
    M.Duration := 0.5 / MoveAngle;
    FMovers.Add(M);
  end else
  if (Cls = 'func_rotating') or (Cls = 'func_fx_rotating') then
  begin
    M := TD3Mover.Create;
    M.Brush := B;
    M.Kind := mkRotating;
    M.RotSpeed := E.FloatValue('speed', 100);
    if E.BoolValue('x_axis') then
      M.RotAxis := D3ToCge(Vector3(1, 0, 0))
    else
    if E.BoolValue('y_axis') then
      M.RotAxis := D3ToCge(Vector3(0, 1, 0))
    else
      M.RotAxis := D3ToCge(Vector3(0, 0, 1));
    M.Angle := E.Angle;
    M.Running := E.BoolValue('start_on', True);
    FMovers.Add(M);
  end;
end;

procedure TD3Game.SpawnSpeaker(const E: TD3MapEntity);
var
  S: TD3Speaker;
  Snd: TCastleSound;
  Shader: TD3SoundShader;
begin
  Snd := SoundFromShader(E.Value('s_shader'));
  if Snd = nil then
    Exit;
  S := TD3Speaker.Create;
  S.Entity := E;
  S.Sound := Snd;
  S.Transform := TCastleTransform.Create(nil);
  S.Transform.Name := 'Speaker_' + IntToStr(FSpeakers.Count);
  S.Transform.Translation := D3ToCge(E.Origin);
  S.Home := S.Transform.Translation;
  S.Placed := S.Home;
  S.HeardPortal := -1;
  S.Source := TCastleSoundSource.Create(S.Transform);
  S.Global := E.BoolValue('s_global');
  { a stereo file has no position in OpenAL (Doom 3 doesn't pan it
    either): not spatial, its distance falloff is OccludeSoundSource's }
  S.Source.Spatial := not S.Global and (Snd.Channels <= 1);
  S.Transform.AddBehavior(S.Source);
  FMap.Add(S.Transform);
  Shader := Decls.SoundShader(E.Value('s_shader'));
  S.Looping := (Shader <> nil) and (Shader.Looping or E.BoolValue('s_looping'));
  if S.Looping then
  begin
    S.On := not E.BoolValue('s_waitfortrigger');
    if S.On then
      S.Source.Sound := Snd;
  end else
  if not E.BoolValue('s_waitfortrigger') then
    S.Source.Play(Snd);
  FSpeakers.Add(S);
end;

function TD3Game.RouteWaypoint(var Route: TD3Route; const Pos, Goal: TVector3;
  const ME: TD3ModelEntity; const Radius: Single): TVector3;
const
  { a reachability point this close (horizontally) is passed }
  Reached = 12;
var
  FromArea, ToArea, I: Integer;
  P: TVector3;
  Nav: TD3AasFile;
begin
  Result := Goal;
  Nav := AasFor(ME);
  if Nav = nil then
    Exit;
  FromArea := ReachableArea(Nav, Pos, Radius * 2);
  ToArea := ReachableArea(Nav, Goal, Radius * 2);
  if (FromArea = 0) or (ToArea = 0) or (FromArea = ToArea) then
    Exit;
  if (Route.FromArea <> FromArea) or (Route.ToArea <> ToArea) or Route.Fly or (Route.Stamp <> Nav.Stamp) then
  begin
    Route.Stamp := Nav.Stamp;
    Route.FromArea := FromArea;
    Route.ToArea := ToArea;
    Route.Fly := False;
    Route.Found := Nav.FindPath(FromArea, ToArea, WalkingTravelFlags, Route.Path);
    Route.ClosedOff := not Route.Found and
      Nav.FindPath(FromArea, ToArea, WalkingTravelFlags, Route.Path, True);
  end;
  if not Route.Found then
    Exit;
  { the first reachability end not reached yet (an origin on an area's
    edge can still be in the area it's leaving) }
  for I := 0 to High(Route.Path) do
  begin
    P := Nav.Areas[Route.Path[I].Area].Reach[Route.Path[I].Reach].Stop;
    if Sqr(P.X - Pos.X) + Sqr(P.Y - Pos.Y) > Sqr(Reached) then
      Exit(P);
  end;
end;

function TD3Game.FlyPathClear(const From, Dest: TVector3; const Radius, Height: Single): Boolean;
var
  A, B, Side: TVector3;
begin
  { its center line, and both sides of it (CGE coordinates) }
  A := D3ToCge(From) + Vector3(0, Height / 2, 0);
  B := D3ToCge(Dest) + Vector3(0, Height / 2, 0);
  Side := TVector3.CrossProduct(B - A, Vector3(0, 1, 0));
  if Side.IsZero then
    Side := Vector3(1, 0, 0);
  Side := Side.Normalize * Radius;
  Result := not MonsterSegmentCollision(A, B) and
    not MonsterSegmentCollision(A + Side, B + Side) and
    not MonsterSegmentCollision(A - Side, B - Side);
end;

function TD3Game.FlyRouteWaypoint(var Route: TD3Route; const Pos, Goal: TVector3;
  const Radius, Height: Single; const ME: TD3ModelEntity): TVector3;
var
  Nav: TD3AasFile;

  function AreaOf(const P: TVector3): Integer;
  begin
    { a flyer's origin is in the air: the area it's in, else the one below }
    Result := Nav.PointAreaNum(P + Vector3(0, 0, 1));
    if Result = 0 then
      Result := Nav.OriginAreaNum(P);
  end;

var
  FromArea, ToArea, I: Integer;
  R: TD3AasReach;
begin
  Result := Goal;
  Nav := AasFor(ME);
  if Nav = nil then
    Exit;
  FromArea := AreaOf(Pos);
  ToArea := AreaOf(Goal);
  if (FromArea = 0) or (ToArea = 0) or (FromArea = ToArea) then
    Exit;
  if (Route.FromArea <> FromArea) or (Route.ToArea <> ToArea) or not Route.Fly or (Route.Stamp <> Nav.Stamp) then
  begin
    Route.Stamp := Nav.Stamp;
    Route.FromArea := FromArea;
    Route.ToArea := ToArea;
    Route.Fly := True;
    Route.Found := Nav.FindPath(FromArea, ToArea, WalkingTravelFlags or TFL_FLY, Route.Path);
    Route.ClosedOff := not Route.Found and
      Nav.FindPath(FromArea, ToArea, WalkingTravelFlags or TFL_FLY, Route.Path, True);
  end;
  if not Route.Found or (Length(Route.Path) = 0) then
    Exit;
  { idAASLocal::FlyPathToGoal: along the route, the furthest reachability
    start or end it can fly straight to; the goal when it sees it }
  Result := Pos;
  for I := 0 to High(Route.Path) do
  begin
    R := Nav.Areas[Route.Path[I].Area].Reach[Route.Path[I].Reach];
    if not FlyPathClear(Pos, R.Start, Radius, Height) then
    begin
      if I = 0 then
        Result := R.Start;
      Exit;
    end;
    Result := R.Start;
    if not FlyPathClear(Pos, R.Stop, Radius, Height) then
      Exit;
    Result := R.Stop;
  end;
  if FlyPathClear(Pos, Goal, Radius, Height) then
    Result := Goal;
end;

function TD3Moveable.Origin: TVector3;
begin
  Result := CgeToD3(Brush.Scene.Translation);
end;

function TD3Moveable.Turned(const V: TVector3): TVector3;
begin
  Result := CgeToD3(RotatePointAroundAxis(Brush.Scene.Rotation, D3ToCge(V)));
end;

function TD3Moveable.WorldHalfSize: TVector3;
var
  AX, AY, AZ: TVector3;
begin
  AX := Turned(Vector3(1, 0, 0));
  AY := Turned(Vector3(0, 1, 0));
  AZ := Turned(Vector3(0, 0, 1));
  Result := Vector3(
    Abs(AX.X) * HalfSize.X + Abs(AY.X) * HalfSize.Y + Abs(AZ.X) * HalfSize.Z,
    Abs(AX.Y) * HalfSize.X + Abs(AY.Y) * HalfSize.Y + Abs(AZ.Y) * HalfSize.Z,
    Abs(AX.Z) * HalfSize.X + Abs(AY.Z) * HalfSize.Y + Abs(AZ.Z) * HalfSize.Z);
end;

function TD3Moveable.Center: TVector3;
begin
  Result := Origin + Turned(CenterOffset);
end;

function TD3Moveable.NearestUpAxis(out Angle: Single): Integer;
var
  I: Integer;
  A: TVector3;
  D, Part, Best: Single;
begin
  Result := 2;
  Best := -MaxSingle;
  Angle := 0;
  for I := 0 to 5 do
  begin
    A := TVector3.Zero;
    A.Data[I mod 3] := 1 - 2 * (I div 3);
    D := Turned(A).Z;
    Part := D / Max(0.1, HalfSize.Data[I mod 3]);
    if Part > Best then
    begin
      Best := Part;
      Result := I;
      Angle := ArcCos(EnsureRange(D, -1, 1));
    end;
  end;
end;

function TD3Game.SpawnMoveable(const B: TD3BrushEntity): TD3Moveable;
var
  M: TD3Moveable;
  E: TD3MapEntity;
  Size: TVector3;
begin
  { idMoveable::Spawn }
  E := B.Entity;
  M := TD3Moveable.Create;
  M.Brush := B;
  M.AtRest := True;
  M.DropPending := not E.BoolValue('nodrop') and
    (GetEnvironmentVariable('CD3_MOVEABLE_DROP') <> '0');
  M.Bounce := EnsureRange(E.FloatValue('bouncyness', 0.6), 0, 1);
  M.DamageDef := E.Value('def_damage');
  M.CanDamage := not E.BoolValue('damageWhenActive');
  M.MinDamageVelocity := E.FloatValue('minDamageVelocity', 100);
  M.MaxDamageVelocity := E.FloatValue('maxDamageVelocity', 200);
  M.Mass := Max(1, E.FloatValue('mass', 100));
  { idPhysics_RigidBody: "density" times the volume (light moveable items) }
  if not E.HasKey('mass') and E.HasKey('density') then
  begin
    Size := B.LocalMax - B.LocalMin;
    M.Mass := Max(1, E.FloatValue('density') * Abs(Size.X * Size.Y * Size.Z));
  end;
  { its clip model's box when "clipmodel" names one (idEntity's clip
    model is the rigid body's shape), else its model's }
  if B.HasClip then
  begin
    M.HalfSize := (B.ClipMax - B.ClipMin) * 0.5;
    M.CenterOffset := (B.ClipMax + B.ClipMin) * 0.5;
  end else
  begin
    M.HalfSize := (B.LocalMax - B.LocalMin) * 0.5;
    M.CenterOffset := (B.LocalMax + B.LocalMin) * 0.5;
  end;
  if B.Scene <> nil then
    M.UpAxis := M.NearestUpAxis(Size.X);
  FMoveables.Add(M);
  Result := M;
end;

function TD3Game.PushMoveableAt(const Point, Impulse: TVector3): Boolean;
var
  M: TD3Moveable;
begin
  for M in FMoveables do
    if not M.Brush.Hidden and (M.Brush.Scene <> nil) and (FindBinding(M.Brush.Scene) = nil) and
       M.Brush.Scene.BoundingBox.Grow(2).Contains(Point) then
    begin
      M.Velocity := M.Velocity + CgeToD3(Impulse) / M.Mass;
      M.AtRest := False;
      WritelnLog('Doom3World', '%s pushed (%.0f units/s)', [M.Brush.Entity.Name, Impulse.Length / M.Mass]);
      Exit(True);
    end;
  Result := False;
end;

procedure TD3Game.WakeMoveablesOn(const M: TD3Moveable);
var
  O: TD3Moveable;
  C, H, OC, OH: TVector3;
begin
  C := M.Center;
  H := M.WorldHalfSize;
  for O in FMoveables do
    if (O <> M) and O.AtRest and not O.Brush.Hidden and (O.Brush.Scene <> nil) then
    begin
      OC := O.Center;
      OH := O.WorldHalfSize;
      if (Abs(OC.Z - OH.Z - (C.Z + H.Z)) < 3) and (Abs(OC.X - C.X) < OH.X + H.X) and
         (Abs(OC.Y - C.Y) < OH.Y + H.Y) then
      begin
        O.AtRest := False;
        O.Settling := False;
      end;
    end;
end;

function TD3Game.PlayerPushMoveables(const Step: TVector3; const SecondsPassed: Single): Single;
var
  Allowed: TVector3;
begin
  Result := PlayerPushMoveables(Step, SecondsPassed, Allowed);
end;

function TD3Game.PlayerPushMoveables(const Step: TVector3; const SecondsPassed: Single;
  out Allowed: TVector3): Single;
const
  { the player's box is 32 wide; the eye's sphere stops a little before
    what it walks into }
  HalfWidth = 16;
  Skin = 6;
var
  M: TD3Moveable;
  It: TD3Item;
  Feet, Dir, Move, Left, C, H: TVector3;
  Speed, Along, Reach, Height, Extent, Carry, HitDist, GapX, GapY, Room: Single;
  IsItem, WasPickable: Boolean;
begin
  Result := 0;
  Allowed := Step;
  if PlayerPush < 0 then
    PlayerPush := Ord(GetEnvironmentVariable('CD3_PLAYER_PUSH') <> '0');
  if PlayerPushBlocks < 0 then
    PlayerPushBlocks := Ord(GetEnvironmentVariable('CD3_PLAYER_PUSH_BLOCKS') <> '0');
  if (PlayerPush = 0) or PlayerDead or (SecondsPassed <= 0) then
    Exit;
  Move := CgeToD3(Step);
  Move.Z := 0;
  if Move.Length < 0.001 then
    Exit;
  Dir := Move.Normalize;
  Left := Move;
  Speed := Move.Length / SecondsPassed;
  Reach := HalfWidth + Skin + Move.Length;
  Feet := CgeToD3(PlayerFeet);
  Height := PlayerBodyHeight;
  for M in FMoveables do
  begin
    if M.Brush.Hidden or (M.Brush.Scene = nil) or (M = FGrabbed) or
       (FindBinding(M.Brush.Scene) <> nil) then
      Continue;
    { idPhysics_RigidBody::IsPushable: not until something sets it off
      (idMoveable::Spawn's DisableImpact) }
    if M.Brush.Entity.BoolValue('notPushable') then
      Continue;
    { PUSHFL_ONLYMOVEABLE: not the moveable items }
    IsItem := False;
    for It in FItems do
      if It.Moveable = M then
      begin
        IsItem := True;
        Break;
      end;
    if IsItem then
      Continue;
    C := M.Center;
    H := M.WorldHalfSize;
    { beside the body's height }
    if (C.Z - H.Z >= Feet.Z + Height) or (C.Z + H.Z <= Feet.Z + 1) then
      Continue;
    { PUSHFL_NOGROUNDENTITIES: stood on }
    if (C.Z + H.Z <= Feet.Z + 18) and (Abs(C.X - Feet.X) < H.X + HalfWidth) and
       (Abs(C.Y - Feet.Y) < H.Y + HalfWidth) then
      Continue;
    if (Abs(C.X - Feet.X) >= H.X + Reach) or (Abs(C.Y - Feet.Y) >= H.Y + Reach) then
      Continue;
    { ahead of the walk }
    if (C.X - Feet.X) * Dir.X + (C.Y - Feet.Y) * Dir.Y <= 0 then
      Continue;
    { it goes along with the player (idPush moves it by the pusher's
      move) up to what is in its way, plus the impulse: mass * 10 * (the
      direction, z + 1); given its speed it would roll over the floor's
      friction and tip }
    Extent := Abs(Dir.X) * H.X + Abs(Dir.Y) * H.Y;
    Carry := Move.Length;
    WasPickable := M.Brush.Scene.Pickable;
    M.Brush.Scene.Pickable := False;
    try
      if MapRay(D3ToCge(C), D3ToCge(Dir), Carry + Extent + 1, HitDist) then
        Carry := Max(0, Min(Carry, HitDist - Extent - 0.5));
    finally
      M.Brush.Scene.Pickable := WasPickable;
    end;
    if Carry > 0 then
      M.Brush.Scene.Translation := M.Brush.Scene.Translation + D3ToCge(Dir * Carry);
    { something stopped it: it stops the player's move into its nearest
      side (moveables are solid to idPhysics_Player), the move along that
      side goes on }
    if (Carry < Move.Length - 0.01) and (PlayerPushBlocks <> 0) then
    begin
      GapX := Abs(C.X - Feet.X) - (H.X + HalfWidth + Skin);
      GapY := Abs(C.Y - Feet.Y) - (H.Y + HalfWidth + Skin);
      if GapX >= GapY then
      begin
        Room := Max(0, GapX) + Abs(Dir.X) * Carry;
        if (Left.X * (C.X - Feet.X) > 0) and (Abs(Left.X) > Room) then
          Left.X := Sign(Left.X) * Room;
      end else
      begin
        Room := Max(0, GapY) + Abs(Dir.Y) * Carry;
        if (Left.Y * (C.Y - Feet.Y) > 0) and (Abs(Left.Y) > Room) then
          Left.Y := Sign(Left.Y) * Room;
      end;
      if FTime >= M.BlockLogTime then
      begin
        M.BlockLogTime := FTime + 3;
        WritelnLog('Doom3World', 'Player stopped by %s at %.0f %.0f %.0f (it can''t go on)',
          [M.Brush.Entity.Name, Feet.X, Feet.Y, Feet.Z]);
      end;
    end;
    Along := M.Velocity.X * Dir.X + M.Velocity.Y * Dir.Y;
    if Along < 10 then
      M.Velocity := M.Velocity + Dir * (10 - Along);
    if M.Velocity.Z < 10 then
      M.Velocity.Z := 10;
    if M.AtRest then
      WakeMoveablesOn(M);
    M.AtRest := False;
    M.Settling := False;
    Result := Result + M.Mass;
    if FTime >= M.PushLogTime then
    begin
      M.PushLogTime := FTime + 3;
      WritelnLog('Doom3World', 'Player pushes %s (mass %.0f, %.0f units a second)',
        [M.Brush.Entity.Name, M.Mass, Speed]);
    end;
  end;
  { Doom 3 (x, y) is the engine's (x, -z); the step's height stays }
  Allowed.X := Left.X;
  Allowed.Z := -Left.Y;
end;

function TD3Game.PushMoveable(const AName: String; const Velocity, Spin: TVector3): Boolean;
var
  M: TD3Moveable;
begin
  for M in FMoveables do
    if SameText(M.Brush.Entity.Name, AName) and not M.Brush.Hidden and (M.Brush.Scene <> nil) then
    begin
      M.Velocity := M.Velocity + Velocity;
      M.AngVel := M.AngVel + Spin;
      M.AtRest := False;
      M.Settling := False;
      WritelnLog('Doom3World', '%s pushed (%.0f units/s, spin %.1f)', [AName, Velocity.Length, Spin.Length]);
      Exit(True);
    end;
  Result := False;
end;

function TD3Game.MoveableOf(const E: TD3MapEntity): TD3Moveable;
begin
  for Result in FMoveables do
    if Result.Brush.Entity = E then
      Exit;
  Result := nil;
end;

{ Items and the inventory ---------------------------------------------------- }

function LangString(const S: String): String;
begin
  Result := D3LangString(S);
end;

procedure TD3Game.SpawnItem(const E: TD3MapEntity);
var
  It: TD3Item;
  Size: Single;
  Lo, Hi: TVector3;
begin
  { idItem::Spawn }
  It := TD3Item.Create;
  It.Entity := E;
  if E.Name <> '' then
    It.Brush := FMap.FindBrush(E.Name);
  It.SpawnOrigin := E.Origin;
  It.Number := FMap.MapFile.Entities.IndexOf(E);
  It.Spin := E.BoolValue('spin');
  It.CanPickUp := not (E.BoolValue('triggerFirst') or E.BoolValue('no_touch'));
  { touched within triggersize of its origin, else its model's bounds
    (idMoveableItem: expanded by triggersize, 16 by default) }
  if (E.Value('spawnclass') <> 'idMoveableItem') and E.HasKey('triggersize') then
  begin
    Size := E.FloatValue('triggersize');
    It.Box := Box3D(It.SpawnOrigin - Vector3(Size, Size, Size), It.SpawnOrigin + Vector3(Size, Size, Size));
  end else
  begin
    if It.Brush <> nil then
    begin
      Lo := It.Brush.LocalMin;
      Hi := It.Brush.LocalMax;
    end else
    begin
      Lo := Vector3(-16, -16, 0);
      Hi := Vector3(16, 16, 16);
    end;
    if E.Value('spawnclass') = 'idMoveableItem' then
    begin
      Size := E.FloatValue('triggersize', 16);
      Lo := Lo - Vector3(Size, Size, Size);
      Hi := Hi + Vector3(Size, Size, Size);
    end;
    { rotation ignored: items are small }
    It.Box := Box3D(It.SpawnOrigin + Lo, It.SpawnOrigin + Hi);
  end;
  if E.BoolValue('start_off') and (It.Brush <> nil) then
    It.Brush.SetHidden(True);
  { idMoveableItem: a physics object (shots push it; the pickup box goes
    with it) }
  It.BoxRel := It.Box.Translate(-It.SpawnOrigin);
  if (E.Value('spawnclass') = 'idMoveableItem') and not It.Spin and (It.Brush <> nil) and
     (It.Brush.Scene <> nil) then
    It.Moveable := SpawnMoveable(It.Brush);
  FItems.Add(It);
end;

function TD3Game.MoveableItemAt(const P: TVector3; const Margin: Single): Boolean;
var
  It: TD3Item;
begin
  for It in FItems do
    if not It.PickedUp and (It.Moveable <> nil) and not It.Box.IsEmpty and
       It.Box.Grow(Margin).Contains(P) then
      Exit(True);
  Result := False;
end;

function TD3Game.ItemOf(const E: TD3MapEntity): TD3Item;
begin
  for Result in FItems do
    if Result.Entity = E then
      Exit;
  Result := nil;
end;

procedure TD3Game.InitInventory;
var
  Def: TStringList;
  I: Integer;
  K: String;
begin
  { the damage effects and powerups of the last map end }
  ClearPowerUps;
  FDvFinish := -1000;
  FKnockVel := TVector3.Zero;
  FKnockTime := 0;
  FKnockAir := False;
  FKnockRise := 0;
  { idPlayer::Spawn: full stamina; worldspawn's no_stamina turns it off }
  FNoStamina := (FMap <> nil) and (FMap.MapFile <> nil) and (FMap.MapFile.Entities.Count > 0) and
    StrToBoolDef(FMap.MapFile.Entities[0].Value('no_stamina'), False);
  FStamina := StaminaMax;
  FRunFraction := 0;
  FCrouched := False;
  FLastDamageDir := TVector3.Zero;
  FBodyCrouched := False;
  FBodyTransition := False;
  FWorldFlashLogged := -1000;
  FEyeHeight := PlayerEyeHeight;
  FKickFinish := 0;
  { the step up's and the landing's dips (a saved game sets the clock back:
    the old times would be in its future) }
  FStepUpTime := -1000;
  FLandTime := -1000;
  FBlobs := nil;
  FLastDamageTime := -1000;
  FLastArmorPulse := -1000;
  FPainDebounce := -1000;
  { idInventory::RestoreInventory with the player's spawnArgs }
  FAmmo.Clear;
  FCarried.Clear;
  FreeAndNil(FWeapon);
  FIdealSlot := -1;
  FAttackPulse := 0;
  WeaponBits := 0;
  for I := 0 to High(WeaponDefs) do
  begin
    WeaponDefs[I] := '';
    Clip[I] := -1;
  end;
  MaxHealth := 100;
  MaxArmor := 100;
  { idGameLocal::SpawnPlayer: worldspawn's def_player names the player's
    entityDef (Doom 3 BFG's Resurrection of Evil and Lost Mission maps:
    their own weapons and start inventory) }
  Def := nil;
  if (FMap <> nil) and (FMap.MapFile <> nil) and (FMap.MapFile.Entities.Count > 0) and
     (FMap.MapFile.Entities[0].Value('def_player') <> '') then
  begin
    Def := Decls.EntityDef(FMap.MapFile.Entities[0].Value('def_player'));
    if Def <> nil then
      WritelnLog('Doom3World', 'Player def "%s" (worldspawn''s def_player)',
        [FMap.MapFile.Entities[0].Value('def_player')]);
  end;
  if Def = nil then
    Def := Decls.EntityDef('player_doommarine');
  if Def = nil then
    Def := Decls.EntityDef('player_test');
  FPlayerDef := Def;
  if Def = nil then
    Exit;
  MaxHealth := StrToIntDef(Def.Values['maxhealth'], 100);
  MaxArmor := StrToIntDef(Def.Values['maxarmor'], 100);
  Armor := StrToIntDef(Def.Values['armor'], 50);
  for I := 0 to High(WeaponDefs) do
    WeaponDefs[I] := Def.Values['def_weapon' + IntToStr(I)];
  for I := 0 to Def.Count - 1 do
  begin
    K := LowerCase(Def.Names[I]);
    if Copy(K, 1, 5) = 'ammo_' then
      FAmmo.AddOrSetValue(K, StrToIntDef(Def.ValueFromIndex[I], 0));
  end;
  if Def.Values['weapon'] <> '' then
    Give('weapon', Def.Values['weapon']);
end;

function TD3Game.AmmoCount(const AmmoClass: String): Integer;
begin
  if not FAmmo.TryGetValue(LowerCase(AmmoClass), Result) then
    Result := 0;
end;

procedure TD3Game.SetAmmo(const AmmoClass: String; const Count: Integer);
begin
  FAmmo.AddOrSetValue(LowerCase(AmmoClass), Count);
end;

function TD3Game.MaxAmmo(const AmmoClass: String): Integer;
begin
  Result := 0;
  if FPlayerDef <> nil then
    Result := StrToIntDef(FPlayerDef.Values['max_' + LowerCase(AmmoClass)], 0);
end;

function TD3Game.WeaponSlot(const WeaponName: String): Integer;
var
  I: Integer;
begin
  for I := 0 to High(WeaponDefs) do
    if (WeaponDefs[I] <> '') and SameText(WeaponDefs[I], Trim(WeaponName)) then
      Exit(I);
  Result := -1;
end;

function TD3Game.HasWeapon(const Slot: Integer): Boolean;
begin
  Result := (Slot >= 0) and (Slot <= High(WeaponDefs)) and ((WeaponBits and (Cardinal(1) shl Slot)) <> 0);
end;

function TD3Game.Give(const Stat, Value: String): Boolean;
var
  S, AmmoClass: String;
  Amount, Have, Limit, I: Integer;
  Names: TStringArray;
  WeaponDef: TStringList;
begin
  { idPlayer::Give, idInventory::Give }
  Result := True;
  S := LowerCase(Stat);
  Amount := StrToIntDef(Trim(Value), 0);
  if S = 'health' then
  begin
    if Health >= MaxHealth then
      Exit(False);
    Health := Min(Health + Amount, MaxHealth);
  end else
  if Copy(S, 1, 5) = 'ammo_' then
  begin
    Have := AmmoCount(S);
    Limit := MaxAmmo(S);
    if Have >= Limit then
      Exit(False);
    Inc(Have, Amount);
    if (Limit > 0) and (Have > Limit) then
      Have := Limit;
    SetAmmo(S, Have);
  end else
  if S = 'armor' then
  begin
    if Armor >= MaxArmor then
      Exit(False);
    Armor := Min(Armor + Amount, MaxArmor);
  end else
  if Copy(S, 1, 7) = 'inclip_' then
  begin
    { the clip of the weapon using this ammo: set, not added }
    AmmoClass := Copy(S, 8, MaxInt);
    for I := 0 to High(WeaponDefs) do
      if WeaponDefs[I] <> '' then
      begin
        WeaponDef := Decls.EntityDef(WeaponDefs[I]);
        if (WeaponDef <> nil) and SameText(WeaponDef.Values['ammoType'], AmmoClass) then
        begin
          Clip[I] := Amount;
          Break;
        end;
      end;
  end else
  if S = 'weapon' then
  begin
    Result := False;
    Names := Value.Split([',']);
    for I := 0 to High(Names) do
    begin
      Amount := WeaponSlot(Names[I]);
      if Amount < 0 then
      begin
        WritelnWarning('Doom3World', 'Unknown weapon "%s"', [Trim(Names[I])]);
        Continue;
      end;
      if not HasWeapon(Amount) then
      begin
        WeaponBits := WeaponBits or (Cardinal(1) shl Amount);
        Result := True;
      end;
    end;
  end else
  if (S = 'item') or (S = 'icon') or (S = 'name') then
    Result := False
  else
  if S = 'berserk' then
    Result := GivePowerUp(PowerupBerserk, StrToFloatDef(Trim(Value), 0, DefaultFormatSettings))
  else
  if S = 'mega' then
    Result := GivePowerUp(PowerupMegaHealth, StrToFloatDef(Trim(Value), 0, DefaultFormatSettings))
  else
  if S = 'stamina' then
  begin
    { idPlayer::Give: up to 100 (more than pm_stamina: running at full
      speed for longer) }
    Result := FStamina < 100;
    if Result then
      FStamina := Min(100, FStamina + StrToFloatDef(Trim(Value), 0, DefaultFormatSettings));
  end else
  if S = 'adrenaline' then
    Result := GivePowerUp(PowerupAdrenaline, StrToFloatDef(Trim(Value), 0, DefaultFormatSettings))
  else
  if S = 'helltime' then
    Result := GivePowerUp(PowerupHelltime, StrToFloatDef(Trim(Value), 0, DefaultFormatSettings))
  else
  if S = 'invulnerability' then
    Result := GivePowerUp(PowerupInvulnerability, StrToFloatDef(Trim(Value), 0, DefaultFormatSettings))
  else
  if S = 'envirosuit' then
    Result := GivePowerUp(PowerupEnvirosuit, StrToFloatDef(Trim(Value), 0, DefaultFormatSettings))
  else
  if S = 'envirotime' then
    Result := GivePowerUp(PowerupEnvirotime, StrToFloatDef(Trim(Value), 0, DefaultFormatSettings))
  else
  if S = 'air' then
  begin
    { idPlayer::Give: percent of the full supply (air canisters) }
    Result := FAirTics < AirTicsMax;
    if Result then
      FAirTics := Min(AirTicsMax, FAirTics + StrToFloatDef(Trim(Value), 0, DefaultFormatSettings) / 100 * AirTicsMax);
  end else
  if S = 'heartrate' then
    { no heart rate yet: taken, nothing happens }
    Result := True
  else
  if (S = 'desc') or (S = 'icon') or (S = 'name') then
    { Doom 3 BFG's idInventory::Give ignores the item's texts }
    Result := False
  else
  begin
    Unsupported('inventory stat ' + S);
    Result := False;
  end;
end;

function TD3Game.PickupItem(const Item: TD3Item): Boolean;
var
  E: TD3MapEntity;
  I: Integer;
  K, ItemName: String;
begin
  Result := False;
  if Item.PickedUp or PlayerDead then
    Exit;
  E := Item.Entity;
  { Doom 3 BFG's idPlayer::GiveItem: no flashlight weapon (the armor has
    one); the item stays }
  if FMountedFlashlight and
     ((Pos('weapon_flashlight', E.Name) > 0) or (Pos('weapon_flashlight', E.ClassName_) > 0) or
      (Pos('weapon_flashlight', E.Value('inv_weapon')) > 0)) then
    Exit;
  ItemName := LangString(E.Value('inv_name', E.Name));
  { idItem::GiveToPlayer: carried items (keys, PDAs, video discs) go to
    the inventory, the others give their inv_ keys }
  if E.Value('spawnclass') = 'idItemPowerup' then
    { idItemPowerup::GiveToPlayer: its "type" for "time" seconds }
    Result := GivePowerUp(E.IntValue('type', 0), E.FloatValue('time', 30))
  else
  if E.BoolValue('inv_carry') or (E.Value('spawnclass') = 'idPDAItem') or
     (E.Value('spawnclass') = 'idMoveablePDAItem') or (E.Value('spawnclass') = 'idVideoCDItem') then
  begin
    FCarried.Add(ItemName);
    { idPDAItem::GiveToPlayer: pda_name; idVideoCDItem: video }
    if (E.Value('spawnclass') = 'idPDAItem') or (E.Value('spawnclass') = 'idMoveablePDAItem') then
      GivePDA(E.Value('pda_name', 'personal'))
    else
    if E.Value('spawnclass') = 'idVideoCDItem' then
      GiveVideo(E.Value('video'));
    Result := True;
  end else
    for I := 0 to E.Pairs.Count - 1 do
    begin
      K := LowerCase(E.Pairs.Names[I]);
      if (Copy(K, 1, 4) = 'inv_') and (K <> 'inv_carry') then
        if Give(Copy(K, 5, MaxInt), E.Pairs.ValueFromIndex[I]) then
        begin
          Result := True;
          { idInventory::Give with ui_autoSwitch (on by default): a new
            weapon is raised }
          if (K = 'inv_weapon') and AutoSwitch and not FWeaponsDisabled then
          begin
            FSelectWeaponName := Trim(E.Pairs.ValueFromIndex[I].Split([','])[0]);
            FSelectWeaponAt := FTime;
          end;
        end;
    end;
  if not Result then
    Exit;
  { idItem::Pickup }
  Item.PickedUp := True;
  if Item.Brush <> nil then
    Item.Brush.SetHidden(True);
  PlaySoundAt(E.Value('snd_acquire'), D3ToCge(Item.SpawnOrigin));
  WritelnLog('Doom3World', 'Picked up %s (%s)', [E.Name, ItemName]);
  Message(ItemName);
  ActivateTargets(E);
end;

function TD3Game.PickUpStartKit(const Feet: TVector3; const Radius: Single): Integer;
var
  It: TD3Item;
  E: TD3MapEntity;
begin
  Result := 0;
  for It in FItems do
  begin
    E := It.Entity;
    if It.PickedUp or not It.CanPickUp or E.BoolValue('hide') or
       (Copy(LowerCase(E.ClassName_), 1, 7) <> 'weapon_') or
       (PointsDistance(It.SpawnOrigin, Feet) > Radius) then
      Continue;
    if PickupItem(It) then
      Inc(Result);
  end;
end;

procedure TD3Game.UpdateItems;
var
  It: TD3Item;
  Feet, Org: TVector3;
  PlayerBox: TBox3D;
  Ms: Int64;
begin
  if FItems.Count = 0 then
    Exit;
  Feet := CgeToD3(PlayerFeet);
  { the player's bounds, pm_bboxwidth 32, pm_normalheight 74 }
  PlayerBox := Box3D(Feet + Vector3(-16, -16, 0), Feet + Vector3(16, 16, PlayerBodyHeight));
  Ms := Round(FTime * 1000);
  for It in FItems do
  begin
    if It.PickedUp then
      Continue;
    if It.Spin and (It.Brush <> nil) and (It.Brush.Scene <> nil) then
    begin
      { idItem::Think }
      Org := It.SpawnOrigin;
      Org.Z := Org.Z + 4 + Cos((Ms + 2000) * (0.005 + It.Number * 0.00001)) * 4;
      It.Brush.Scene.Translation := D3ToCge(Org);
      SetD3Rotation(It.Brush.Scene, YawMatrix((Ms and 4095) * 360 / -4096));
    end;
    if (It.Moveable <> nil) and not It.Moveable.AtRest then
      It.Box := It.BoxRel.Translate(It.Moveable.Origin);
    { noclip touches no items (idPlayer::Think's TouchTriggers) }
    if It.CanPickUp and not PlayerDead and (NoclipTouchesTriggers or not PlayerFlying) and
       ((It.Brush = nil) or not It.Brush.Hidden) and
       It.Box.Collision(PlayerBox) then
      PickupItem(It);
  end;
end;

function TD3Game.InventoryStatus: String;
var
  I: Integer;
  Pair: specialize TPair<String, Integer>;
  Keys: TStringList;
begin
  Result := Format('health %d/%d, armor %d/%d', [Health, MaxHealth, Armor, MaxArmor]);
  { why the weapon may not fire }
  if FWeaponsDisabled then
    Result := Result + ', weapons disabled';
  if FInfluenceLevel <> 0 then
    Result := Result + ', influence ' + IntToStr(FInfluenceLevel);
  if FGuiFocus <> nil then
    Result := Result + ', GUI focus';
  if FTalkFocus <> nil then
    Result := Result + ', talk focus';
  if FPlayerDef = nil then
    Result := Result + ', no player def';
  Result := Result + LineEnding + 'weapons:';
  for I := 0 to High(WeaponDefs) do
    if HasWeapon(I) then
      Result := Result + Format(' %d %s (clip %d)', [I, WeaponDefs[I], Clip[I]]);
  Keys := TStringList.Create;
  try
    Keys.Sorted := True;
    for Pair in FAmmo do
      Keys.Add(Format('%s %d/%d', [Pair.Key, Pair.Value, MaxAmmo(Pair.Key)]));
    Keys.Delimiter := ',';
    Keys.StrictDelimiter := True;
    Result := Result + LineEnding + 'ammo: ' + StringReplace(Keys.DelimitedText, ',', ', ', [rfReplaceAll]);
  finally
    Keys.Free;
  end;
  FCarried.Delimiter := ',';
  FCarried.StrictDelimiter := True;
  Result := Result + LineEnding + 'items: ' + StringReplace(FCarried.DelimitedText, ',', ', ', [rfReplaceAll]);
end;

procedure TD3Game.GiveAll;
var
  I: Integer;
  K: String;
begin
  Health := Max(Health, MaxHealth);
  Armor := Max(Armor, MaxArmor);
  for I := 0 to High(WeaponDefs) do
    if WeaponDefs[I] <> '' then
      WeaponBits := WeaponBits or (Cardinal(1) shl I);
  if FPlayerDef <> nil then
    for I := 0 to FPlayerDef.Count - 1 do
    begin
      K := LowerCase(FPlayerDef.Names[I]);
      if Copy(K, 1, 9) = 'max_ammo_' then
        SetAmmo(Copy(K, 5, MaxInt), StrToIntDef(FPlayerDef.ValueFromIndex[I], 0));
    end;
end;

{ Weapons ------------------------------------------------------------------- }

function TD3Weapon.ScriptObjectName: String;
begin
  Result := '';
  if Def <> nil then
  begin
    Result := Def.Values['weapon_scriptobject'];
    if Result = '' then
      Result := Def.Values['scriptobject'];
  end;
end;

destructor TD3Weapon.Destroy;
begin
  if (View <> nil) and (Holder <> nil) then
    Holder.Remove(View.Scene);
  FreeAndNil(View);
  FreeAndNil(Holder);
  if (World <> nil) and (WorldHolder <> nil) then
    WorldHolder.Remove(World.Scene);
  FreeAndNil(World);
  FreeAndNil(WorldHolder);
  FreeAndNil(Obj);
  inherited Destroy;
end;

procedure TD3Weapon.SetFlag(const AName: String; const Value: Boolean);
var
  I: Integer;
begin
  if (Obj <> nil) and Obj.Typ.FindField(AName, I) then
    Obj.Fields[I] := D3FloatValue(Ord(Value));
end;

function TD3Weapon.Flag(const AName: String): Boolean;
var
  I: Integer;
begin
  Result := (Obj <> nil) and Obj.Typ.FindField(AName, I) and (D3ValueToFloat(Obj.Fields[I]) <> 0);
end;

function TD3Weapon.Scripted: Boolean;
begin
  Result := (Obj <> nil) and (Thread <> nil);
end;

function TD3Game.HasAmmo(const AmmoClass: String; const Required: Integer): Integer;
begin
  if (AmmoClass = '') or (Required <= 0) then
    Exit(-1);
  Result := AmmoCount(AmmoClass);
  if Result < 0 then
    Exit(-1);
  Result := Result div Required;
end;

procedure TD3Game.UseAmmo(const AmmoClass: String; const Amount: Integer);
begin
  if (HasAmmo(AmmoClass, Amount) <= 0) or (AmmoCount(AmmoClass) < 0) then
    Exit;
  SetAmmo(AmmoClass, AmmoCount(AmmoClass) - Amount);
end;

function TD3Game.PlayerViewAxis: TMatrix3;
var
  D: TVector3;
begin
  if PlayerViewDir.IsZero then
    D := Vector3(1, 0, 0)
  else
    D := CgeToD3(PlayerViewDir);
  Result := AnglesMatrix(Vector3(D3DirPitch(D), D3DirYaw(D), 0));
end;

procedure TD3Game.PrepareWeaponViews;
var
  Names: TStringList;
  Item: TD3Item;
  I: Integer;
  S, Done: String;
  Def: TStringList;
  Decl: TD3ModelDecl;
  Md5: TD3Md5Model;
  Inst: TD3Md5Instance;
begin
  FPreparedViews.Clear;
  FreeAndNil(FPreparedViewsHolder);
  Names := TStringList.Create;
  try
    Names.Sorted := True;
    Names.Duplicates := dupIgnore;
    for I := 0 to High(WeaponDefs) do
      if HasWeapon(I) then
        Names.Add(LowerCase(WeaponDefs[I]));
    for Item in FItems do
      for S in Item.Entity.Value('inv_weapon').Split([',']) do
        if Trim(S) <> '' then
          Names.Add(LowerCase(Trim(S)));
    Done := '';
    for S in Names do
    begin
      { Doom 3 BFG: the flashlight weapons are never raised }
      if FMountedFlashlight and (Copy(S, 1, Length('weapon_flashlight')) = 'weapon_flashlight') then
        Continue;
      Def := Decls.EntityDef(S);
      if Def = nil then
        Continue;
      Decl := Decls.ModelDecl(Def.Values['model_view']);
      if Decl = nil then
        Continue;
      Md5 := Md5Cache.Model(Decl.Mesh);
      if Md5 = nil then
        Continue;
      if FPreparedViewsHolder = nil then
      begin
        FPreparedViewsHolder := TCastleTransform.Create(nil);
        FPreparedViewsHolder.SetTransient;
        FPreparedViewsHolder.Name := 'PreparedWeaponViews';
        FPreparedViewsHolder.Collides := False;
        FPreparedViewsHolder.Pickable := False;
        FPreparedViewsHolder.Exists := False;
        FMap.Add(FPreparedViewsHolder);
      end;
      Inst := TD3Md5Instance.Create(Md5, Decl.Anims, Decl.Skin);
      Inst.Scene.Collides := False;
      Inst.Scene.Pickable := False;
      Inst.Scene.CastShadows := False;
      FPreparedViewsHolder.Add(Inst.Scene);
      FPreparedViews.Add(Inst);
      Done := Done + ' ' + S;
    end;
    if Done <> '' then
      WritelnLog('Doom3World', 'Weapon view models prepared:%s', [Done]);
  finally
    Names.Free;
  end;
end;

function TD3Game.SpawnWeapon(const Slot: Integer): TD3Weapon;
var
  W: TD3Weapon;
  T: TD3ScriptType;
  Decl: TD3ModelDecl;
  Md5: TD3Md5Model;
  Avail: Integer;
begin
  { idWeapon::GetWeaponDef }
  W := TD3Weapon.Create;
  Result := W;
  W.Slot := Slot;
  W.DefName := WeaponDefs[Slot];
  W.Def := Decls.EntityDef(W.DefName);
  W.Status := wsReady;
  if W.Def = nil then
  begin
    WritelnWarning('Doom3World', 'No weapon def "%s"', [W.DefName]);
    Exit;
  end;
  W.AmmoType := W.Def.Values['ammoType'];
  W.AmmoRequired := StrToIntDef(W.Def.Values['ammoRequired'], 0);
  W.ClipSize := StrToIntDef(W.Def.Values['clipSize'], 0);
  W.ProjectileDef := W.Def.Values['def_projectile'];
  W.MeleeDef := W.Def.Values['def_melee'];
  W.MeleeDistance := StrToFloatDef(W.Def.Values['melee_distance'], 64, DefaultFormatSettings);
  W.KickTime := StrToFloatDef(W.Def.Values['muzzle_kick_time'], 0, DefaultFormatSettings);
  W.KickMaxTime := StrToFloatDef(W.Def.Values['muzzle_kick_maxtime'], 0, DefaultFormatSettings);
  W.KickAngles := ParseVector3(W.Def.Values['muzzle_kick_angles'], TVector3.Zero);
  W.KickOffset := ParseVector3(W.Def.Values['muzzle_kick_offset'], TVector3.Zero);
  W.FlashColor := ParseVector3(W.Def.Values['flashColor'], TVector3.Zero);
  W.FlashRadius := StrToFloatDef(W.Def.Values['flashRadius'], 0, DefaultFormatSettings);
  W.FlashTime := StrToFloatDef(W.Def.Values['flashTime'], 0.25, DefaultFormatSettings);
  W.FlashStart := -1000;
  W.BrassDef := W.Def.Values['def_ejectBrass'];
  W.BrassDelay := StrToFloatDef(W.Def.Values['ejectBrassDelay'], 0, DefaultFormatSettings) / 1000;
  W.AngleOffsetAverages := StrToFloatDef(W.Def.Values['weaponAngleOffsetAverages'], 10, DefaultFormatSettings);
  W.AngleOffsetScale := StrToFloatDef(W.Def.Values['weaponAngleOffsetScale'], 0.25, DefaultFormatSettings);
  W.AngleOffsetMax := StrToFloatDef(W.Def.Values['weaponAngleOffsetMax'], 10, DefaultFormatSettings);
  W.OffsetTime := StrToFloatDef(W.Def.Values['weaponOffsetTime'], 400, DefaultFormatSettings) / 1000;
  W.OffsetScale := StrToFloatDef(W.Def.Values['weaponOffsetScale'], 0.005, DefaultFormatSettings);
  { the clip: full the first time (Clip -1), within the ammo carried }
  if (Clip[Slot] < 0) or (Clip[Slot] > W.ClipSize) then
  begin
    Clip[Slot] := W.ClipSize;
    Avail := HasAmmo(W.AmmoType, W.AmmoRequired);
    if (Avail >= 0) and (Clip[Slot] > Avail) then
      Clip[Slot] := Avail;
  end;
  { the view model }
  Decl := Decls.ModelDecl(W.Def.Values['model_view']);
  if Decl <> nil then
  begin
    Md5 := Md5Cache.Model(Decl.Mesh);
    if Md5 <> nil then
    begin
      W.View := TD3Md5Instance.Create(Md5, Decl.Anims, Decl.Skin);
      W.View.FrameCommands := Decl.FrameCommands;
      W.View.OnFrameCommand := @WeaponFrameCommand;
      W.View.Scene.Collides := False;
      W.View.Scene.Pickable := False;
      W.View.Scene.CastShadows := False;
      W.View.Scene.Translation := D3ToCge(Decl.Offset);
      W.Holder := TCastleTransform.Create(nil);
      W.Holder.SetTransient;
      W.Holder.Name := 'ViewWeapon';
      W.Holder.Collides := False;
      W.Holder.Pickable := False;
      { Doom 3's weaponDepthHack: drawn in front of the world (depth range
        0..0.1), so it never pokes into walls }
      W.Holder.RenderLayer := rlFront;
      W.Holder.Add(W.View.Scene);
      { hidden until it plays an anim (idWeapon::Event_PlayAnim shows it) }
      W.Holder.Exists := False;
      FMap.Add(W.Holder);
    end;
  end;
  SpawnWorldWeapon(W);
  { the script object, its init in its thread (idWeapon's thread) }
  T := nil;
  if FScript <> nil then
    { idWeapon::GetWeaponDef reads "weapon_scriptobject" }
    T := FScript.FindType(W.ScriptObjectName);
  if T <> nil then
  begin
    W.Obj := TD3ScriptObject.Create(T);
    W.Thread := FScript.NewPersistentThread('weapon ' + W.DefName);
    W.Thread.Tag := WeaponHandle;
    W.Status := wsHolstered;
    FScript.RestartThread(W.Thread, T.FindMethodToRun('init'), WeaponHandle);
    { idWeapon::Raise }
    W.SetFlag('WEAPON_RAISEWEAPON', True);
  end;
  WritelnLog('Doom3World', 'Weapon %d: %s (%s, clip %d)', [Slot, W.DefName,
    BoolToStr(W.Scripted, 'script ' + W.ScriptObjectName, 'built-in pistol'), Clip[Slot]]);
end;

procedure TD3Game.RemoveWeapon(const WeaponName: String);
var
  Slot: Integer;
begin
  Slot := WeaponSlot(Trim(WeaponName));
  if Slot < 0 then
    Exit;
  WeaponBits := WeaponBits and not (Cardinal(1) shl Slot);
  WritelnLog('Doom3World', 'Weapon %s removed', [Trim(WeaponName)]);
end;

{ Doom 3 BFG: the flashlight weapons can't be selected (idPlayer::
  SelectWeapon, NextBestWeapon, UpdateFlashlight skip weapon_flashlight) }
function TD3Game.FlashlightWeaponSlot(const Slot: Integer): Boolean;
begin
  Result := FMountedFlashlight and (Slot >= 0) and (Slot < Length(WeaponDefs)) and
    (Copy(WeaponDefs[Slot], 1, Length('weapon_flashlight')) = 'weapon_flashlight');
end;

procedure TD3Game.SelectWeapon(const Slot: Integer);
begin
  if HasWeapon(Slot) and not FlashlightWeaponSlot(Slot) then
    FIdealSlot := Slot;
end;

procedure TD3Game.NextWeapon(const Delta: Integer);
var
  I, Slot: Integer;
begin
  Slot := FIdealSlot;
  for I := 1 to Length(WeaponDefs) do
  begin
    Slot := (Slot + Delta + Length(WeaponDefs)) mod Length(WeaponDefs);
    if HasWeapon(Slot) and not FlashlightWeaponSlot(Slot) then
    begin
      FIdealSlot := Slot;
      Exit;
    end;
  end;
end;

procedure TD3Game.ReloadWeapon;
begin
  FReloadRequested := True;
end;

procedure TD3Game.AttackOnce;
begin
  FAttackPulse := 1;
end;

procedure TD3Game.UpdateWeapon(const SecondsPassed: Single);
var
  W: TD3Weapon;
  Axis: TMatrix3;
  Source: TCastleSoundSource;
begin
  UpdatePlayerMotion(SecondsPassed);
  if FPlayerDef = nil then
    Exit;
  { the weapon to start with: current_weapon (the pistol), else the first }
  if (FIdealSlot < 0) or not HasWeapon(FIdealSlot) then
  begin
    FIdealSlot := -1;
    SelectWeapon(StrToIntDef(FPlayerDef.Values['current_weapon'], 1));
    if FIdealSlot < 0 then
      NextWeapon(1);
    if FIdealSlot < 0 then
      Exit;
  end;
  { idPlayer::UpdateWeapon: lower the weapon, switch once it's holstered }
  if not PlayerDead and ((FWeapon = nil) or (FWeapon.Slot <> FIdealSlot)) then
  begin
    if (FWeapon = nil) or not FWeapon.Scripted or (FWeapon.Status = wsHolstered) then
    begin
      if FWeapon <> nil then
      begin
        FPreviousWeaponName := FWeapon.DefName;
        FGrabbed := nil;
        FGrabEnabled := False;
        DropHeldProjectile(FWeapon);
        if (FScript <> nil) and (FWeapon.Thread <> nil) then
          FScript.FreeThread(FWeapon.Thread);
        FreeAndNil(FWeapon);
      end;
      FWeapon := SpawnWeapon(FIdealSlot);
    end else
    if FWeapon.Status in [wsReady, wsOutOfAmmo, wsReload] then
      FWeapon.SetFlag('WEAPON_LOWERWEAPON', True);
  end;
  W := FWeapon;
  if W = nil then
    Exit;
  if W.Scripted then
  begin
    UpdateWeaponFlags(W);
    W.SetFlag('WEAPON_RELOAD', FReloadRequested);
  end;
  FReloadRequested := False;
  FAttackPulse := Max(0, FAttackPulse - SecondsPassed);
  { target_enableweapons' weapon, selected 0.5 s later }
  if (FSelectWeaponName <> '') and (FTime >= FSelectWeaponAt) then
  begin
    if WeaponSlot(FSelectWeaponName) >= 0 then
      SelectWeapon(WeaponSlot(FSelectWeaponName));
    FSelectWeaponName := '';
  end;

  { its sounds follow the player }
  if FSoundSources.TryGetValue(WeaponHandle, Source) and (Source.Parent <> nil) then
    Source.Parent.Translation := FPlayerEye;
end;

procedure TD3Game.UpdateWeaponFlags(const W: TD3Weapon);
begin
  { a state asked by the script's last turn (idWeapon::SetState) }
  if W.HasIdeal then
  begin
    W.HasIdeal := False;
    W.StateName := W.IdealName;
    FScript.RestartThread(W.Thread, W.IdealFunction, WeaponHandle);
  end;
  { looking at a GUI, the attack button clicks it (idPlayer::Weapon_GUI) }
  W.SetFlag('WEAPON_ATTACK', (Attack or (FAttackPulse > 0)) and not PlayerDead and (FGuiFocus = nil) and
    (FTalkFocus = nil) and not FWeaponsDisabled and (FInfluenceLevel = 0));
  { idPlayer::Weapon_GUI lowers the weapon while a GUI has the focus, and
    while weapons are disabled (hiddenWeapon) }
  if ((FGuiFocus <> nil) or (FTalkFocus <> nil) or FWeaponsDisabled or (FInfluenceLevel <> 0)) and
     (W.Status in [wsReady, wsOutOfAmmo, wsReload]) then
    W.SetFlag('WEAPON_LOWERWEAPON', True)
  else
  if (FGuiFocus = nil) and (FTalkFocus = nil) and not FWeaponsDisabled and (FInfluenceLevel = 0) and
     (W.Status = wsHolstered) and
     (W.Slot = FIdealSlot) and
     not PlayerDead then
    W.SetFlag('WEAPON_RAISEWEAPON', True);
end;

function TD3Game.ScriptMoverBusy(const M: TD3ScriptMover): Boolean;
begin
  Result := M.Busy;
  { by the clock: a move a tic of this frame started (MoverWaitTics) may
    be over before the movers' update sees it }
  if Result and MoverTics then
    Result := (M.Moving and (FScriptNow < M.MoveStart + M.MoveDuration)) or
      (M.Rotating and not M.RotContinuous and (FScriptNow < M.RotStart + M.RotDuration));
end;

procedure TD3Game.MoverWaitTics(const SecondsPassed: Single);
const
  Tic = 1 / 60;
  MaxTics = 30;
var
  I, J, Extra: Integer;
  T: TD3ScriptThread;
  M: TD3ScriptMover;
  Waiting: array of TD3ScriptThread;
begin
  { Doom 3 runs its threads 60 times a second: a script waiting for a
    mover goes on in the tic the move ends, and a loop of short moves
    (le_underground2's arm: its fingers 64 times 1 unit, each waited for)
    takes the same game time at any frame rate. In a long frame the
    threads waiting on a script mover get the turns of the tics that
    passed; the frame's last tic is the VM's own Update. Env
    CD3_MOVER_TICS=0: one turn a frame. }
  FScriptNow := FTime;
  if not MoverTics then
    Exit;
  Extra := Min(Round(SecondsPassed / Tic) - 1, MaxTics);
  for I := 1 to Extra do
  begin
    FScriptNow := FTime - (Extra + 1 - I) * Tic;
    Waiting := nil;
    for J := 0 to FScript.ThreadCount - 1 do
    begin
      T := FScript.ThreadAt(J);
      if ((T.State = tsWaitEntity) and FScriptMovers.TryGetValue(T.WaitingFor, M) and
          not ScriptMoverBusy(M)) or
         { the map's threads that wait a frame (sys.waitFrame: delta1's
           reactor_move ramps the rings' speed over 410 tics, which took
           twice as long at 30 FPS) }
         (FrameTics and (T.State = tsWaitFrame) and (T.Tag = 0)) then
      begin
        SetLength(Waiting, Length(Waiting) + 1);
        Waiting[High(Waiting)] := T;
      end;
    end;
    for T in Waiting do
      FScript.UpdateThread(T, FScriptNow);
  end;
  FScriptNow := FTime;
end;

procedure TD3Game.WeaponScriptTics(const SecondsPassed: Single);
const
  Tic = 1 / 60;
  { a stalled frame (a load, a shader compile) is not played again }
  MaxTics = 30;
var
  I, Extra: Integer;
  W: TD3Weapon;
begin
  { Doom 3's game runs 60 tics a second whatever the frame rate, and the
    weapons' scripts count them (the chaingun waits 7 between shots): in
    a long frame the weapon's thread gets the turns of the tics that
    passed, or the weapons fire slower the lower the frame rate is. The
    frame's last tic is the VM's own Update. }
  W := FWeapon;
  if (W = nil) or not W.Scripted or (W.Thread = nil) or (FScript = nil) then
    Exit;
  Extra := Min(Round(SecondsPassed / Tic) - 1, MaxTics);
  for I := 1 to Extra do
  begin
    FScript.UpdateThread(W.Thread, FTime - (Extra + 1 - I) * Tic);
    if FWeapon <> W then
      Exit;
    UpdateWeaponFlags(W);
  end;
end;

{ Doom 3 matrix helpers (rows are the axes): A * B, and V * M (the sum of
  V's components times M's rows: local to world) }
function D3MatMul(const A, B: TMatrix3): TMatrix3;
var
  I, J, K: Integer;
  Sum: Single;
begin
  for I := 0 to 2 do
    for K := 0 to 2 do
    begin
      Sum := 0;
      for J := 0 to 2 do
        Sum := Sum + A.Data[I, J] * B.Data[J, K];
      Result.Data[I, K] := Sum;
    end;
end;

function D3VecMat(const V: TVector3; const M: TMatrix3): TVector3;
var
  K: Integer;
begin
  for K := 0 to 2 do
    Result.Data[K] := V.X * M.Data[0, K] + V.Y * M.Data[1, K] + V.Z * M.Data[2, K];
end;

procedure TD3Game.UpdatePlayerMotion(const SecondsPassed: Single);
const
  MinBobSpeed = 5;
  LandDeflectTime = 0.15;
  LandReturnTime = 0.3;
  { idPlayer's STEPUP_TIME, pm_stepsize }
  StepUpTime = 0.2;
  StepSize = 16;
var
  Vel, DV, Local: TVector3;
  Axis: TMatrix3;
  BobMove, Delta, Speed, F, DZ, T: Single;
  Stepped, Airborne: Boolean;

  procedure LogAccel(const Dir: TVector3);
  begin
    FAccelTimes[FAccelCount and High(FAccelTimes)] := FTime;
    FAccelDirs[FAccelCount and High(FAccelDirs)] := Dir;
    Inc(FAccelCount);
  end;

begin
  if SecondsPassed <= 0 then
    Exit;
  Vel := TVector3.Zero;
  if FHasPrevEye then
    Vel := CgeToD3(PlayerFeet - FPrevEye) / SecondsPassed;
  { the feet: the eye going down to crouch isn't a fall }
  FPrevEye := PlayerFeet;
  FHasPrevEye := True;
  { a teleport isn't a move (nor a fall) }
  if Vel.Length > 2000 then
  begin
    Vel := TVector3.Zero;
    FFalling := False;
  end;
  DZ := Vel.Z * SecondsPassed;
  Airborne := PlayerJumping or FFalling;

  { a step up (idPhysics_Player's step, then idPlayer::BobCycle): the body
    is up at once, the view follows within 200 ms; steps in a row add up,
    to 2 steps at most }
  if PlayerByPhysics then
  begin
    Airborne := FPlayerPhysics.Airborne;
    DZ := FPlayerPhysics.StepUp;
    { up or down (PMF_STEPPED_UP, PMF_STEPPED_DOWN) }
    Stepped := Abs(DZ) > 0.01;
  end else
  Stepped := not PlayerFlying and not PlayerOnLadder and not Airborne and (DZ > 1) and (DZ <= 2 * StepSize + 1) and
    (Vector2(Vel.X, Vel.Y).Length > MinBobSpeed);
  if Stepped then
  begin
    T := FTime - FStepUpTime;
    if T < StepUpTime then
      FStepUpDelta := FStepUpDelta * (StepUpTime - T) / StepUpTime + DZ
    else
      FStepUpDelta := DZ;
    FStepUpDelta := Min(FStepUpDelta, 2 * StepSize);
    FStepUpTime := FTime;
    { not a vertical move for the view's angles and the bob }
    if PlayerByPhysics then
      Vel.Z := Vel.Z - DZ / SecondsPassed
    else
      Vel.Z := 0;
  end;

  { falls: from where the descent started (the top of a jump) to where it
    stops, with Doom 3's gravity (idPlayer::CrashLand) }
  if PlayerByPhysics then
  begin
    FFalling := FPlayerPhysics.Airborne;
    CrashLand(FPlayerPhysics.LandDrop);
    FPlayerPhysics.StepUp := 0;
    FPlayerPhysics.LandDrop := 0;
  end else
  if PlayerFlying or PlayerOnLadder then
    FFalling := False
  else
  { on a slope: a fall ends where it reached it, going on down is none }
  if PlayerOnSlope then
  begin
    if FFalling then
    begin
      FFalling := False;
      CrashLand(FFallStartZ - CgeToD3(PlayerFeet).Z);
    end;
  end
  else
  if not FFalling and (DZ < -0.5) and (Vel.Z < -40) then
  begin
    FFalling := True;
    FFallStartZ := CgeToD3(PlayerFeet).Z - DZ;
  end else
  if FFalling and (Vel.Z > -40) then
  begin
    FFalling := False;
    CrashLand(FFallStartZ - CgeToD3(PlayerFeet).Z);
  end;
  Airborne := PlayerJumping or FFalling;
  { movement changes (idPlayer logs the move keys' changes, in view space:
    forward, right; a jump bounces the weapon) }
  DV := Vel - FPlayerVelocity;
  Axis := PlayerViewAxis;
  Local := Vector3(TVector3.DotProduct(DV, Vector3(Axis.Data[0, 0], Axis.Data[0, 1], 0)),
    -TVector3.DotProduct(DV, Vector3(Axis.Data[1, 0], Axis.Data[1, 1], 0)), 0);
  if Vector2(Local.X, Local.Y).Length > 30 then
    LogAccel(Local * (127 / 140));
  if PlayerJumping and (DV.Z > 150) then
    LogAccel(Vector3(0, 0, 200));
  FPlayerVelocity := Vel;
  FXYSpeed := Vector2(Vel.X, Vel.Y).Length;
  { idPlayer::BobCycle: on the ground and moving }
  if Airborne or (FXYSpeed <= MinBobSpeed) then
  begin
    FBobCycle := 0;
    FBobFracSin := 0;
  end else
  begin
    { pm_walkbob 0.3 at walking speed (140), pm_runbob 0.4 running (220) }
    BobMove := 0.3 + 0.1 * EnsureRange((FXYSpeed - 140) / 80, 0, 1);
    FBobCycle := FBobCycle + BobMove * SecondsPassed * 1000;
    FBobCycle := FBobCycle - 256 * Floor(FBobCycle / 256);
    FBobFracSin := Abs(Sin((Trunc(FBobCycle) and 127) / 127 * Pi));
  end;

  { the view's bob (idPlayer::BobCycle): pitch and roll from the velocity
    (pm_runpitch 0.002, pm_runroll 0.005) and the bob (pm_bobpitch,
    pm_bobroll 0.002 at 200 units a second at least), the roll the other
    way on every other step; up to 6 units up (pm_bobup 0.005); the dip
    of a landing, 150 ms down and 300 ms back }
  FViewBobAngles := TVector3.Zero;
  FViewBobAngles.X := TVector3.DotProduct(Vel, Vector3(Axis.Data[0, 0], Axis.Data[0, 1], Axis.Data[0, 2])) * 0.002;
  FViewBobAngles.Z := -TVector3.DotProduct(Vel, Vector3(Axis.Data[1, 0], Axis.Data[1, 1], Axis.Data[1, 2])) * 0.005;
  Speed := Max(FXYSpeed, 200);
  FViewBobAngles.X := FViewBobAngles.X + FBobFracSin * 0.002 * Speed;
  if (Trunc(FBobCycle) and 128) <> 0 then
    FViewBobAngles.Z := FViewBobAngles.Z - FBobFracSin * 0.002 * Speed
  else
    FViewBobAngles.Z := FViewBobAngles.Z + FBobFracSin * 0.002 * Speed;
  FViewBob := Vector3(0, 0, Min(6, FBobFracSin * FXYSpeed * 0.005));
  { below the body just after a step up }
  { (times from before a saved game's restore are in its future: no dip) }
  T := FTime - FStepUpTime;
  if (T >= 0) and (T < StepUpTime) then
    FViewBob.Z := FViewBob.Z - FStepUpDelta * (StepUpTime - T) / StepUpTime;
  Delta := FTime - FLandTime;
  if Delta < 0 then
    F := 0
  else
  if Delta < LandDeflectTime then
    F := Delta / LandDeflectTime
  else
  if Delta < LandDeflectTime + LandReturnTime then
    F := 1 - (Delta - LandDeflectTime) / LandReturnTime
  else
    F := 0;
  FViewBob.Z := FViewBob.Z + FLandChange * F;
  FWeaponLand := FLandChange * 0.25 * F;
end;

procedure TD3Game.CrashLand(const FallHeight: Single);
const
  Gravity = 1066;
var
  Delta: Single;
  DamageName: String;
  Fallback, Amount: Integer;
  Def: TStringList;
begin
  { idPlayer::CrashLand: delta is the landing speed squared / 10000 }
  if FallHeight <= 0 then
    Exit;
  Delta := 2 * Gravity * FallHeight * 0.0001;
  LastFallDelta := Delta;
  DamageName := '';
  Fallback := 0;
  if Delta > 65 then
  begin
    FLandChange := -32;
    DamageName := 'damage_fatalfall';
    Fallback := 1000;
  end else
  if Delta > 45 then
  begin
    FLandChange := -24;
    DamageName := 'damage_hardfall';
    Fallback := 25;
  end else
  if Delta > 30 then
  begin
    FLandChange := -16;
    DamageName := 'damage_softfall';
    Fallback := 10;
  end else
  if Delta > 7 then
    FLandChange := -8
  else
    Exit;
  FLandTime := FTime;
  if DamageName = '' then
    Exit;
  { no falling damage on a noDamage surface (textures/common/cushion:
    hellhole's start drops the player 577 units onto one) }
  if (FMap.Collision <> nil) and (FMap.Collision.World <> nil) and
    FMap.Collision.World.NoDamageAt(CgeToD3(PlayerFeet)) then
  begin
    WritelnLog('Doom3World', 'Fall of %.0f units onto a noDamage surface: no damage', [FallHeight]);
    Exit;
  end;
  { the game's damage defs, else Doom 3's values }
  Amount := Fallback;
  Def := Decls.EntityDef(DamageName);
  if Def <> nil then
    Amount := StrToIntDef(Def.Values['damage'], Fallback);
  WritelnLog('Doom3World', 'Fall of %.0f units: %s (%d)', [FallHeight, DamageName, Amount]);
  { no pain cry: the landing sound instead (idPlayer::CrashLand sets
    pain_debounce_time for its landing anim) }
  FPainDebounce := FTime + 1;
  PlayerSound('snd_land_hard');
  DamagePlayer(Amount, DamageName, Vector3(0, -1, 0));
end;

function TD3Game.ViewBobOffset: TVector3;
begin
  if ViewBobEnabled and not PlayerDead then
    Result := D3ToCge(FViewBob)
  else
    Result := TVector3.Zero;
end;

function TD3Game.ViewBobAngles: TVector3;
var
  Offset: Single;
  I: Integer;
begin
  if ViewBobEnabled and not PlayerDead then
    Result := FViewBobAngles
  else
    Result := TVector3.Zero;
  { idPlayerView::ShakeAxis: shaking sounds }
  if not PlayerDead then
    Result := Result + FShakeAngles;
  { the damage kick (idPlayerView::AngleOffset: the kick times the time
    left squared, in ms, times g_kickAmplitude 0.0001, within 70 degrees) }
  if not PlayerDead and (FTime < FKickFinish) then
  begin
    Offset := (FKickFinish - FTime) * 1000;
    for I := 0 to 2 do
      Result.Data[I] := Result.Data[I] + EnsureRange(FKickAngles.Data[I] * Sqr(Offset) * 0.0001, -70, 70);
  end;
end;

function TD3Game.BobbedViewAxis: TMatrix3;
var
  D: TVector3;
begin
  if PlayerViewDir.IsZero then
    D := Vector3(1, 0, 0)
  else
    D := CgeToD3(PlayerViewDir);
  Result := AnglesMatrix(Vector3(D3DirPitch(D), D3DirYaw(D), 0) + ViewBobAngles);
end;

procedure TD3Game.SetWeaponInvisible(const W: TD3Weapon; const Value: Boolean);
var
  I: Integer;
  App: TAppearanceNode;
  Mat: TMaterialNode;
begin
  W.Invisible := Value;
  if Length(W.SavedAlphaModes) <> Length(W.View.MeshShapes) then
    SetLength(W.SavedAlphaModes, Length(W.View.MeshShapes));
  for I := 0 to High(W.View.MeshShapes) do
  begin
    App := W.View.MeshShapes[I].Appearance;
    if (App = nil) or not (App.Material is TMaterialNode) then
      Continue;
    Mat := TMaterialNode(App.Material);
    if Value then
    begin
      W.SavedAlphaModes[I] := App.AlphaMode;
      Mat.Transparency := 0.65;
      Mat.EmissiveColor := Vector3(0.05, 0.15, 0.3);
      App.AlphaMode := amBlend;
    end else
    begin
      Mat.Transparency := 0;
      Mat.EmissiveColor := TVector3.Zero;
      App.AlphaMode := W.SavedAlphaModes[I];
    end;
  end;
end;

procedure TD3Game.PresentWeapon(const W: TD3Weapon);
var
  ViewAxis, Axis: TMatrix3;
  D, Origin, GunOfs, Fwd: TVector3;
  Angles, Current, Lag: TVector3;
  Scale, FracSin, T, F, Left, Amount, Tau, K: Single;
  I: Integer;
begin
  ViewAxis := BobbedViewAxis;
  if PlayerViewDir.IsZero then
    D := Vector3(1, 0, 0)
  else
    D := CgeToD3(PlayerViewDir);
  Current := Vector3(D3DirPitch(D), D3DirYaw(D), 0);
  { the view weapon lags behind turns (idPlayer::GunTurningOffset: the
    view angles averaged over weaponAngleOffsetAverages frames at 60 a
    second; here smoothed over that time) }
  if not FHasSmoothedView then
  begin
    FSmoothedView := Vector2(Current.X, Current.Y);
    FHasSmoothedView := True;
  end;
  Tau := Max(1, W.AngleOffsetAverages) / 60 / 2;
  K := 1 - Exp(-Max(0, FTime - FLastPresentTime) / Tau);
  FLastPresentTime := FTime;
  FSmoothedView.X := FSmoothedView.X + Normalize180(Current.X - FSmoothedView.X) * K;
  FSmoothedView.Y := FSmoothedView.Y + Normalize180(Current.Y - FSmoothedView.Y) * K;
  Lag := Vector3(Normalize180(FSmoothedView.X - Current.X), Normalize180(FSmoothedView.Y - Current.Y), 0) *
    W.AngleOffsetScale;
  for I := 0 to 2 do
    Lag.Data[I] := EnsureRange(Lag.Data[I], -W.AngleOffsetMax, W.AngleOffsetMax);
  { and behind moves (idPlayer::GunAcceleratingOffset) }
  GunOfs := TVector3.Zero;
  for I := Max(0, FAccelCount - Length(FAccelTimes)) to FAccelCount - 1 do
  begin
    T := FTime - FAccelTimes[I and High(FAccelTimes)];
    if (T < 0) or (T >= W.OffsetTime) then
      Continue;
    F := (Cos(T / W.OffsetTime * 2 * Pi) - 1) * 0.5;
    GunOfs := GunOfs + FAccelDirs[I and High(FAccelDirs)] * (F * W.OffsetScale);
  end;
  { the bob (idPlayer::CalculateViewWeaponPos): angles, on odd steps the
    other way; the view's bob up and down (idPlayer::BobCycle) }
  if (Trunc(FBobCycle) and 128) <> 0 then
    Scale := -FXYSpeed
  else
    Scale := FXYSpeed;
  Angles.X := FXYSpeed * FBobFracSin * 0.005;
  Angles.Y := Scale * FBobFracSin * 0.01;
  Angles.Z := Scale * FBobFracSin * 0.005;
  Angles := Angles + Lag;
  { a speed sensitive idle drift }
  FracSin := (FXYSpeed + 40) * Sin(FTime) * 0.01;
  Angles := Angles + Vector3(FracSin, FracSin, FracSin);
  { at the bobbing eye; a landing drops it a quarter more }
  Origin := CgeToD3(FPlayerEye + ViewBobOffset) + Vector3(0, 0, FWeaponLand) + D3VecMat(GunOfs, ViewAxis);
  Axis := D3MatMul(AnglesMatrix(Angles), ViewAxis);
  { muzzle kick (idWeapon::MuzzleRise) }
  Left := W.KickEndTime - FTime;
  if (Left > 0) and (W.KickMaxTime > 0) then
  begin
    Amount := Min(Left, W.KickMaxTime) / W.KickMaxTime;
    Origin := Origin - D3VecMat(W.KickOffset * Amount, Axis);
    Axis := D3MatMul(AnglesMatrix(W.KickAngles * Amount), Axis);
  end;
  W.Holder.Translation := D3ToCge(Origin);
  SetD3Rotation(W.Holder, Axis);
  { invisibility: the weapon's invisibility skin in Doom 3 (a refracting
    shimmer); here its lit surfaces turn see-through with a cold glow }
  if W.Invisible <> PowerUpActive(PowerupInvisibility) then
    SetWeaponInvisible(W, not W.Invisible);

  UpdateFlashSurfaces(W, W.View);
  { the flash light at the view model's "flash" joint }
  if (W.FlashRadius > 0) and (FTime < W.FlashStart + W.FlashTime) then
  begin
    Fwd := D3ToCge(Vector3(ViewAxis.Data[0, 0], ViewAxis.Data[0, 1], ViewAxis.Data[0, 2]));
    FMuzzleFlashPos := FlashPosition(W.View, Fwd, FPlayerEye + Fwd * 24);
  end;
end;

procedure TD3Game.UpdateFlashSurfaces(const W: TD3Weapon; const Model: TD3Md5Instance);
var
  I: Integer;
  Ctx: TD3ExprContext;
  Mat: TD3Material;
begin
  FillChar(Ctx, SizeOf(Ctx), 0);
  Ctx.Time := FTime;
  for I := 0 to 3 do
    Ctx.Parms[I] := 1;
  Ctx.Parms[4] := -W.FlashStart;
  for I := 0 to High(Model.MeshShapes) do
  begin
    Mat := Decls.Material(Model.MeshMaterials[I]);
    if Mat.StageCondition <> nil then
      Model.MeshShapes[I].Visible := Mat.StageCondition.Eval(Ctx) <> 0;
  end;
end;

function TD3Game.FlashPosition(const Model: TD3Md5Instance; const Fwd, Fallback: TVector3): TVector3;
var
  JointPos, Start: TVector3;
  Dist: Single;
begin
  if Model.JointPosition('flash', JointPos) then
    Result := Model.Scene.LocalToWorld(JointPos)
  else
    Result := Fallback;
  Start := Result - Fwd * 16;
  if FMap.World.WorldRayCast(Start, Fwd, Dist) = nil then
    Dist := 24;
  Result := Start + Fwd * (Min(Dist, 24) - 8);
end;

function TD3Game.MuzzleFlash(out Position, Color: TVector3; out Radius: Single): Boolean;
var
  W: TD3Weapon;
begin
  W := FWeapon;
  Result := (W <> nil) and W.Scripted and (W.View <> nil) and W.Holder.Exists and
    (W.FlashRadius > 0) and (FTime < W.FlashStart + W.FlashTime);
  if not Result then
    Exit;
  Position := FMuzzleFlashPos;
  Color := W.FlashColor;
  Radius := W.FlashRadius;
end;

function TD3Game.MuzzleFlashStart: Single;
begin
  Result := 0;
  if FWeapon <> nil then
    Result := FWeapon.FlashStart;
end;

function TD3Game.MuzzleFlashShader: String;
begin
  Result := '';
  if (FWeapon <> nil) and (FWeapon.Def <> nil) then
    Result := FWeapon.Def.Values['mtr_flashShader'];
end;

procedure TD3Game.WeaponFrameCommand(const Sender: TD3Md5Instance; const Command: String);
var
  Cmd, Arg, Shader: String;
begin
  if (FWeapon = nil) or (FWeapon.View <> Sender) then
    Exit;
  Cmd := LowerCase(Copy(Command, 1, Pos(' ', Command + ' ') - 1));
  Arg := Trim(Copy(Command, Length(Cmd) + 2, MaxInt));
  if Copy(Cmd, 1, 5) = 'sound' then
  begin
    { sound, sound_weapon, sound_item...: a key of the weapon def, or a
      shader }
    Shader := FWeapon.Def.Values[Arg];
    if Shader = '' then
      Shader := Arg;
    StartScriptSound(WeaponHandle, Shader, 0);
  end else
  if (Cmd = 'object_call') and (FScript <> nil) and (FWeapon.Obj <> nil) and
     (FWeapon.Obj.Typ.FindMethodToRun(Arg) <> nil) then
    { a method of the weapon's script object (the artifact's Launch) }
    FScript.StartThread(FWeapon.Obj.Typ.FindMethodToRun(Arg), WeaponHandle);
end;

function TD3Game.WeaponEvent(const W: TD3Weapon; const Thread: TD3ScriptThread; const N: String;
  const Args: TD3ValueArray; var EventResult: TD3Value): Boolean;
var
  Anim: String;
  Amount, Avail: Integer;

  function ArgF(const Index: Integer): Single;
  begin
    Result := D3ValueToFloat(Args[Index]);
  end;

  function ArgStr(const Index: Integer): String;
  begin
    Result := D3ValueToString(Args[Index]);
  end;

  procedure PlayViewAnim(const Loop: Boolean);
  var
    Blend: Single;
  begin
    W.AnimDoneTime := 0;
    if W.View = nil then
      Exit;
    Anim := W.View.ResolveAnim(ArgStr(1));
    { idWeapon::Event_PlayAnim: cross-faded over the blend frames set
      (weaponState, setBlendFrames: 24 a second, FRAME2MS), used once }
    Blend := W.BlendFrames / 24;
    W.BlendFrames := 0;
    if (Anim = '') or not W.View.PlayAnim(Anim, Loop, Blend) then
    begin
      Unsupported(Format('weapon anim %s of %s', [ArgStr(1), W.DefName]));
      Exit;
    end;
    W.Holder.Exists := True;
    if not Loop then
      W.AnimDoneTime := FTime + W.View.AnimDurationOf(Anim);
  end;

begin
  Result := True;
  case N of
    'weaponState':
      begin
        { idWeapon::Event_WeaponState: the thread switches next frame }
        W.IdealFunction := W.Obj.Typ.FindMethodToRun(ArgStr(0));
        W.IdealName := ArgStr(0);
        W.HasIdeal := True;
        W.BlendFrames := Round(ArgF(1));
        if Thread = W.Thread then
          Thread.Yield;
      end;
    'weaponReady':
      begin
        W.Status := wsReady;
        W.SetFlag('WEAPON_RAISEWEAPON', False);
      end;
    'weaponOutOfAmmo':
      begin
        W.Status := wsOutOfAmmo;
        W.SetFlag('WEAPON_RAISEWEAPON', False);
      end;
    'weaponReloading': W.Status := wsReload;
    'weaponHolstered':
      begin
        W.Status := wsHolstered;
        W.SetFlag('WEAPON_LOWERWEAPON', False);
        if W.Holder <> nil then
          W.Holder.Exists := False;
      end;
    'weaponRising':
      begin
        W.Status := wsRising;
        W.SetFlag('WEAPON_LOWERWEAPON', False);
      end;
    'weaponLowering':
      begin
        W.Status := wsLowering;
        W.SetFlag('WEAPON_RAISEWEAPON', False);
      end;
    'useAmmo':
      begin
        Amount := Round(ArgF(0)) * W.AmmoRequired;
        UseAmmo(W.AmmoType, Amount);
        if (W.ClipSize > 0) and (W.AmmoRequired > 0) then
          Clip[W.Slot] := Max(0, Clip[W.Slot] - Amount);
      end;
    'addToClip':
      begin
        Clip[W.Slot] := Min(Clip[W.Slot] + Round(ArgF(0)), W.ClipSize);
        Avail := HasAmmo(W.AmmoType, W.AmmoRequired);
        if (Avail >= 0) and (Clip[W.Slot] > Avail) then
          Clip[W.Slot] := Avail;
      end;
    'ammoInClip': EventResult := D3FloatValue(Clip[W.Slot]);
    'ammoAvailable': EventResult := D3FloatValue(HasAmmo(W.AmmoType, W.AmmoRequired));
    'totalAmmoCount': EventResult := D3FloatValue(HasAmmo(W.AmmoType, 1));
    'clipSize': EventResult := D3FloatValue(W.ClipSize);
    'playAnim': PlayViewAnim(False);
    'playCycle': PlayViewAnim(True);
    'animDone':
      { blend frames are game frames (60 a second) }
      EventResult := D3FloatValue(Ord(W.AnimDoneTime - ArgF(1) / 60 <= FTime));
    'setBlendFrames': W.BlendFrames := Round(ArgF(1));
    'getBlendFrames': EventResult := D3FloatValue(W.BlendFrames);
    'launchProjectiles':
      LaunchPlayerProjectiles(W, Round(ArgF(0)), ArgF(1), ArgF(2), ArgF(3), ArgF(4));
    'launchProjectilesEllipse':
      { d3xp's double barrel: ( count, spread a, spread b, fuse, power ),
        an ellipse of pellets: its mean spread here }
      LaunchPlayerProjectiles(W, Round(ArgF(0)), (ArgF(1) + ArgF(2)) / 2, ArgF(3), ArgF(4), 1);
    'melee': EventResult := D3FloatValue(Ord(WeaponMelee(W)));
    'getOwner': EventResult := D3EntityValue(PlayerHandle);
    'nextWeapon': NextWeapon(1);
    'autoReload': EventResult := D3FloatValue(Ord(AutoReload));
    'isInvisible': EventResult := D3FloatValue(Ord(PowerUpActive(PowerupInvisibility)));
    'getLightParm': EventResult := D3FloatValue(1);
    'getName': EventResult := D3StringValue(W.DefName);
    'createProjectile':
      begin
        { idWeapon::Event_CreateProjectile: the projectile is made now and
          held at the barrel until launchProjectiles (grenades) }
        if (W.HeldProjectile = nil) and (W.ProjectileDef <> '') then
        begin
          W.HeldProjectile := SpawnProjectile(W.ProjectileDef, 'player', BarrelPosition(W), TVector3.Zero);
          if W.HeldProjectile <> nil then
          begin
            W.HeldProjectile.HeldByWeapon := W;
            WritelnLog('Doom3World', 'Weapon %s holds %s', [W.DefName, W.ProjectileDef]);
          end;
        end;
        { an entity the script can test and talk to (the retail grenade
          only throws "if ( projectile )") }
        if W.HeldProjectile <> nil then
          EventResult := D3EntityValue(HeldProjectileHandle)
        else
          EventResult := D3EntityValue(0);
      end;
    { the world model: an entity of its own in Doom 3; here the weapon's
      own events with handles 1000 + joint (getJointHandle on it) }
    'getWorldModel': EventResult := D3EntityValue(0);
    'getJointHandle':
      { the view model's joint (-1 without it) }
      if W.View <> nil then
        EventResult := D3FloatValue(W.View.Model.JointIndex(ArgStr(0)))
      else
        EventResult := D3FloatValue(-1);
    'setJointAngle':
      { setJointAngle( joint, JOINTMOD_LOCAL / _WORLD, angles ): turned
        after the animation (the chaingun's barrel spin) }
      if (W.View <> nil) and (Round(ArgF(0)) >= 0) then
        W.View.SetJointMod(Round(ArgF(0)), QuatFromAngles(Args[2].V.X, Args[2].V.Y, Args[2].V.Z),
          Round(ArgF(1)) in [1, 2]);
    'clearAllJoints':
      if W.View <> nil then
        W.View.ClearJointMods;
    'setGuiParm', 'setGuiFloat':
      { the weapon's GUI (the BFG's charge display): not drawn here }
      ;
    'ejectBrass': EjectBrass(W);
    'flashlight':
      begin
        { idWeapon::Event_Flashlight: the weapon's light (the flashlight
          weapon): ours is the view's flashlight }
        WritelnLog('Doom3World', 'Weapon %s flashlight %d', [W.DefName, Round(ArgF(0))]);
        if Assigned(FOnFlashlight) then
          FOnFlashlight(ArgF(0) <> 0);
      end;
    'setSkin':
      begin
        if W.View <> nil then
          W.View.SetSkin(Args[0].S);
        if W.World <> nil then
          W.World.SetSkin(Args[0].S);
      end;
    'setLightParm':
      { the muzzle flash light's color }
      if (Round(ArgF(0)) >= 0) and (Round(ArgF(0)) <= 2) then
        W.FlashColor.Data[Round(ArgF(0))] := ArgF(1);
    'setLightParms': W.FlashColor := Vector3(ArgF(0), ArgF(1), ArgF(2));
    'allowDrop', 'netReload', 'netEndReload', 'setShaderParm', 'setShaderParms', 'setColor':
      ; { no effect here yet }
    'hide':
      if W.Holder <> nil then
        W.Holder.Exists := False;
    'show':
      if W.Holder <> nil then
        W.Holder.Exists := True;
    'getKey': EventResult := D3StringValue(W.Def.Values[ArgStr(0)]);
    'getFloatKey', 'getIntKey', 'getBoolKey':
      EventResult := D3FloatValue(StrToFloatDef(W.Def.Values[ArgStr(0)], 0, DefaultFormatSettings));
    'getVectorKey': EventResult := D3VectorValue(ParseVector3(W.Def.Values[ArgStr(0)], TVector3.Zero));
    'startSound':
      EventResult := D3FloatValue(StartScriptSound(WeaponHandle, W.Def.Values[ArgStr(0)], Round(ArgF(1))));
    'startSoundShader':
      EventResult := D3FloatValue(StartScriptSound(WeaponHandle, ArgStr(0), Round(ArgF(1))));
    'stopSound': StopScriptSound(WeaponHandle, Round(ArgF(0)));
    else
      Result := False;
  end;
end;

var
  { CD3_MESH_HITS: -1 not read yet }
  MeshHitsOn: Integer = -1;

function TD3Game.RayMonster(const Origin, Dir: TVector3; const MaxDist: Single;
  out Dist: Single): TD3Monster;
var
  Mon: TD3Monster;
  D, ToCenter, Closest, Entrance, LocalOrigin, LocalDir, LocalHit: TVector3;
  T, EntranceDist, Scale: Single;
  Box: TBox3D;
  Scene: TCastleTransform;
  MaterialName: String;
begin
  { monsters as vertical cylinders (their box's size) }
  Result := nil;
  Dist := MaxDist;
  D := Dir.Normalize;
  if MeshHitsOn < 0 then
    MeshHitsOn := Ord(GetEnvironmentVariable('CD3_MESH_HITS') <> '0');
  for Mon in FMonsters do
  begin
    if (Mon.State = msDead) or not Mon.Model.Holder.Exists then
      Continue;
    ToCenter := Mon.Center - Origin;
    T := TVector3.DotProduct(ToCenter, D);
    if (T > 0) and (T < Dist) then
    begin
      Closest := Origin + D * T;
      if (Sqr(Closest.X - Mon.Center.X) + Sqr(Closest.Z - Mon.Center.Z) < Sqr(Mon.HitRadius)) and
         (Abs(Closest.Y - Mon.Center.Y) < Mon.HitHeight / 2) then
      begin
        Result := Mon;
        Dist := T;
        Continue;
      end;
    end;
    { Doom 3's shots hit the combat model, the drawn mesh: parts out of the
      box (the hunter's heart, a raised arm) are hit too; the mesh's
      triangles where its bounding box is in the way. Env CD3_MESH_HITS=0:
      the cylinders only }
    if (MeshHitsOn = 0) or (Mon.Model.Instance = nil) or (Mon.Model.Instance.Scene = nil) or
       not Mon.Model.Holder.Visible then
      Continue;
    Scene := Mon.Model.Instance.Scene;
    Box := Scene.WorldBoundingBox;
    if Box.IsEmpty or not Box.TryRayEntrance(Entrance, EntranceDist, Origin, D) or
       (EntranceDist >= Dist) then
      Continue;
    LocalOrigin := Scene.WorldToLocal(Origin);
    LocalDir := Scene.WorldToLocalDirection(D);
    if LocalDir.IsZero then
      Continue;
    Scale := LocalDir.Length;
    if Mon.Model.Instance.MaterialHit(LocalOrigin, LocalDir, Dist * Scale, MaterialName, LocalHit) then
    begin
      T := PointsDistance(Origin, Scene.LocalToWorld(LocalHit));
      if T < Dist then
      begin
        Result := Mon;
        Dist := T;
      end;
    end;
  end;
end;

procedure TD3Game.DamageMonster(const Mon: TD3Monster; const Amount: Integer);
begin
  DamageMonster(Mon, Amount, '', TVector3.Zero);
end;

function TD3Game.DamageInfo(const DefName: String; const DefaultDamage: Integer): TD3DamageInfo;
var
  Def: TStringList;
begin
  Result := Default(TD3DamageInfo);
  Result.Damage := DefaultDamage;
  Result.Knockback := 20;
  Def := nil;
  if DefName <> '' then
    Def := Decls.EntityDef(DefName);
  if Def = nil then
    Exit;
  Result.Found := True;
  Result.Damage := StrToIntDef(Def.Values['damage'], DefaultDamage);
  Result.Knockback := StrToFloatDef(Def.Values['knockback'], 20, DefaultFormatSettings);
  Result.Gib := StrToIntDef(Def.Values['gib'], 0) <> 0;
  Result.NoGod := StrToIntDef(Def.Values['noGod'], 0) <> 0;
  Result.NoArmor := StrToIntDef(Def.Values['noArmor'], 0) <> 0;
  Result.Burn := StrToIntDef(Def.Values['burn'], 0) <> 0;
end;

function TD3Game.MonsterSound(const Mon: TD3Monster; const Key: String): Boolean;
var
  Shader: String;
begin
  Shader := Mon.Model.Entity.Value(Key);
  if (Shader = '') and (Mon.Model.EntityDef <> nil) then
    Shader := Mon.Model.EntityDef.Values[Key];
  Result := Shader <> '';
  if not Result then
    Exit;
  Mon.LastSound := Key;
  WritelnLog('Doom3World', '%s sound %s (%s)', [Mon.Model.Entity.Name, Key, Shader]);
  PlaySoundAt(Shader, Mon.Center);
end;

function TD3Game.MonsterPain(const Mon: TD3Monster; const Damage: Integer): Boolean;
var
  Def: TStringList;
  Threshold: Integer;
  Delay: Single;
begin
  { idActor::Pain: not under pain_threshold, pain_delay apart }
  Result := False;
  Def := Mon.Model.EntityDef;
  Threshold := Mon.Model.Entity.IntValue('pain_threshold', -1);
  if (Threshold < 0) and (Def <> nil) then
    Threshold := StrToIntDef(Def.Values['pain_threshold'], 0);
  if Damage < Max(0, Threshold) then
    Exit;
  if FTime < Mon.PainDebounce then
    Exit;
  Delay := 0;
  if Def <> nil then
    Delay := StrToFloatDef(Def.Values['pain_delay'], 0, DefaultFormatSettings);
  Delay := Mon.Model.Entity.FloatValue('pain_delay', Delay);
  Mon.PainDebounce := FTime + Delay;
  Result := True;
  { a cry by the health left; snd_pain when the def has no sizes }
  if Mon.Health > 75 then
    Result := MonsterSound(Mon, 'snd_pain_small')
  else
  if Mon.Health > 50 then
    Result := MonsterSound(Mon, 'snd_pain_medium')
  else
  if Mon.Health > 25 then
    Result := MonsterSound(Mon, 'snd_pain_large')
  else
    Result := MonsterSound(Mon, 'snd_pain_huge');
  if not Result then
    MonsterSound(Mon, 'snd_pain');
  Result := True;
  { the simple AI flinches with its pain anim (the scripts play their own) }
  if (Mon.Actor = nil) and (Mon.Model.Instance <> nil) and Mon.Model.Instance.HasAnim(Mon.PainAnimName) and
     Mon.Model.Instance.PlayAnim(Mon.PainAnimName, False) then
  begin
    Mon.PainAnim := True;
    Mon.PainTime := Max(Mon.PainTime, Mon.Model.Instance.AnimLength);
  end;
end;

procedure TD3Game.DamageMonster(const Mon: TD3Monster; const Amount: Integer; const DamageDefName: String;
  const Direction: TVector3);
begin
  DamageMonsterAt(Mon, Amount, DamageDefName, Direction, TVector3.Zero, False);
end;

{ Joint K is under joint J (one of its descendants). }
function JointUnder(const Joints: TD3JointArray; const K, J: Integer): Boolean;
var
  P, Guard: Integer;
begin
  P := Joints[K].Parent;
  Guard := 0;
  while (P >= 0) and (Guard < 1000) do
  begin
    if P = J then
      Exit(True);
    P := Joints[P].Parent;
    Inc(Guard);
  end;
  Result := False;
end;

procedure TD3Game.BuildDamageZones(const Mon: TD3Monster);
var
  Def: TStringList;
  I, J, K, N: Integer;
  Key, Zone, Pattern, JointName: String;
  Exclude, Subtree: Boolean;
  Joints: TD3JointArray;
  InZone: array of Boolean;
begin
  { idActor::SetupDamageGroups: "damage_zone <group>" lists joints:
    "*name" a joint and everything under it, "-" excludes, later zones win }
  Mon.ZonesBuilt := True;
  if (Mon.Model.Instance = nil) or (Mon.Model.EntityDef = nil) then
    Exit;
  Def := Mon.Model.EntityDef;
  Joints := Mon.Model.Instance.Model.Joints;
  N := Length(Joints);
  SetLength(Mon.JointZones, N);
  SetLength(Mon.JointScales, N);
  for I := 0 to N - 1 do
    Mon.JointScales[I] := 1;
  for I := 0 to Def.Count - 1 do
  begin
    Key := LowerCase(Def.Names[I]);
    if Copy(Key, 1, 12) <> 'damage_zone ' then
      Continue;
    Zone := Trim(Copy(Def.Names[I], 13, MaxInt));
    InZone := nil;
    SetLength(InZone, N);
    for Pattern in Def.ValueFromIndex[I].Split([' ', #9], TStringSplitOptions.ExcludeEmpty) do
    begin
      JointName := Pattern;
      Exclude := Copy(JointName, 1, 1) = '-';
      if Exclude then
        Delete(JointName, 1, 1);
      Subtree := Copy(JointName, 1, 1) = '*';
      if Subtree then
        Delete(JointName, 1, 1);
      J := Mon.Model.Instance.Model.JointIndex(JointName);
      if J < 0 then
        Continue;
      for K := 0 to N - 1 do
      begin
        { K under J: walk its parents }
        if (K = J) or (Subtree and JointUnder(Joints, K, J)) then
          InZone[K] := not Exclude;
      end;
    end;
    for K := 0 to N - 1 do
      if InZone[K] then
        Mon.JointZones[K] := Zone;
  end;
  for I := 0 to N - 1 do
    if Mon.JointZones[I] <> '' then
      Mon.JointScales[I] := StrToFloatDef(Def.Values['damage_scale ' + Mon.JointZones[I]], 1, DefaultFormatSettings);
end;

function TD3Game.MonsterHitZone(const Mon: TD3Monster; const HitPoint, Direction: TVector3; out Scale: Single): String;
var
  I, Best: Integer;
  P, Local, LocalOrigin, LocalDir, LocalHit: TVector3;
  D, BestD: Single;
  MaterialName: String;
  Scene: TCastleTransform;
begin
  { the joint nearest the hit (idActor's location: the joint of the clip
    model hit) }
  Result := '';
  Scale := 1;
  if not Mon.ZonesBuilt then
    BuildDamageZones(Mon);
  if Length(Mon.JointZones) = 0 then
    Exit;
  Local := Mon.Model.Instance.Scene.WorldToLocal(HitPoint);
  Best := -1;
  { the joint of the mesh triangle the shot hits (idClip::TraceRenderModel:
    the combat model is the rendered mesh, the hit's location its
    NearestJoint): the shot along Direction from 48 before the hit point;
    env CD3_HIT_JOINT=0: the joint nearest the hit point }
  if not Direction.IsZero and (GetEnvironmentVariable('CD3_HIT_JOINT') <> '0') then
  begin
    Scene := Mon.Model.Instance.Scene;
    LocalOrigin := Scene.WorldToLocal(HitPoint - Direction.Normalize * 48);
    LocalDir := Scene.WorldToLocalDirection(Direction.Normalize);
    if not LocalDir.IsZero and
       Mon.Model.Instance.MaterialHit(LocalOrigin, LocalDir, 96 * LocalDir.Length, MaterialName, LocalHit) and
       (Mon.Model.Instance.LastHitJoint >= 0) and (Mon.Model.Instance.LastHitJoint <= High(Mon.JointZones)) then
      Best := Mon.Model.Instance.LastHitJoint;
  end;
  BestD := MaxSingle;
  if Best < 0 then
  for I := 0 to High(Mon.JointZones) do
    if Mon.Model.Instance.JointPosition(Mon.Model.Instance.Model.Joints[I].Name, P) then
    begin
      D := (P - Local).LengthSqr;
      if D < BestD then
      begin
        BestD := D;
        Best := I;
      end;
    end;
  if Best < 0 then
    Exit;
  Result := Mon.JointZones[Best];
  Scale := Mon.JointScales[Best];
end;

function TD3Game.MonsterAimPoint(const Mon: TD3Monster): TVector3;
var
  I, Best: Integer;
  Immune: Boolean;
  P: TVector3;
begin
  Result := Mon.Center;
  if (Mon.Model = nil) or (Mon.Model.Instance = nil) or not Mon.ZonesBuilt then
    Exit;
  Immune := False;
  Best := -1;
  for I := 0 to High(Mon.JointScales) do
  begin
    if Mon.JointScales[I] <= 0 then
      Immune := True;
    if (Best < 0) or (Mon.JointScales[I] > Mon.JointScales[Best]) then
      Best := I;
  end;
  if not Immune or (Best < 0) then
    Exit;
  { all of it shielded for now: the weak spot all the same (a zone's
    joint), ready for when it opens }
  if Mon.JointScales[Best] <= 0 then
  begin
    Best := -1;
    for I := 0 to High(Mon.JointZones) do
      if Mon.JointZones[I] <> '' then
      begin
        Best := I;
        Break;
      end;
    if Best < 0 then
      Exit;
  end;
  if Mon.Model.Instance.JointPosition(Mon.Model.Instance.Model.Joints[Best].Name, P) then
    Result := Mon.Model.Instance.Scene.LocalToWorld(P);
end;

procedure TD3Game.DamageMonsterAt(const Mon: TD3Monster; const Amount: Integer; const DamageDefName: String;
  const Direction, HitPoint: TVector3; const HasHitPoint: Boolean);
var
  Damage: Integer;
  Info: TD3DamageInfo;
  Pain, Gib: Boolean;
  Zone: String;
  Scale: Single;
begin
  if Mon.NoDamage then
    Exit;
  if Mon.State = msDead then
  begin
    { idActor::Damage goes on for a corpse: its health keeps falling, and
      past -20 a gibbing damage def gibs it (a shotgun blast or a rocket
      at a body; env CD3_CORPSE_GIB=0: corpses take no damage) }
    if Mon.Gibbed or not Mon.Model.Holder.Exists or
       (GetEnvironmentVariable('CD3_CORPSE_GIB') = '0') then
      Exit;
    Info := DamageInfo(DamageDefName, Amount);
    Mon.Health := Max(-999, Mon.Health - Amount);
    if Info.Gib and (Mon.Health < -20) and
       Mon.Model.Entity.BoolValue('gib', (Mon.Model.EntityDef <> nil) and
         (StrToIntDef(Mon.Model.EntityDef.Values['gib'], 0) <> 0)) then
      GibMonster(Mon, Direction, DamageDefName);
    Exit;
  end;
  Info := DamageInfo(DamageDefName, Amount);
  { idPlayer::DamageFeedback multiplies the player's damage by
    PowerUpModifier( BERSERK ), which reads as SPEED: 1.7 with berserk }
  Damage := Amount;
  if PowerUpActive(PowerupBerserk) then
    Damage := Round(Damage * 1.7);
  { idActor::GetDamageForLocation and the pain anim of the group hit
    (idActor::Pain: "pain_<group>" if the model has it, not for the legs) }
  Mon.PainAnimName := 'pain';
  Mon.LastHitZone := '';
  if HasHitPoint then
  begin
    Zone := MonsterHitZone(Mon, HitPoint, Direction, Scale);
    Mon.LastHitZone := Zone;
    { idActor::GetDamageForLocation: every joint has its scale, in a
      group or not (setDamageGroupScaleAll 0 makes the whole body immune) }
    if Zone = '' then
      Damage := Ceil(Damage * Scale)
    else
    begin
      Damage := Ceil(Damage * Scale);
      if (Zone <> 'legs') and Mon.Model.Instance.HasAnim('pain_' + Zone) then
        Mon.PainAnimName := 'pain_' + Zone;
      WritelnLog('Doom3World', '%s hit in the %s (x%s, %d)', [Mon.Model.Entity.Name, Zone, FormatFloat('0.##', Scale), Damage]);
    end;
  end;
  Dec(Mon.Health, Damage);
  Inc(Mon.DamageTaken, Max(0, Damage));
  { idActor::Damage: the health is checked against a damage cap }
  if Mon.HasDamageCap and (Mon.Health < Mon.DamageCap) then
    Mon.Health := Mon.DamageCap;
  Mon.PainTime := Max(Mon.PainTime, 0.2);
  Mon.Dormant := False;
  if (Mon.State = msIdle) and (Mon.Actor = nil) then
  begin
    Mon.State := msChase;
    Mon.Model.Instance.PlayAnim('walk');
  end;
  Pain := False;
  if Mon.Health <= 0 then
  begin
    Mon.State := msDead;
    Mon.StateTime := 0;
    WritelnLog('Doom3World', 'Killed %s (%s, %s; %s)', [Mon.Model.Entity.Name, Mon.Model.Entity.ClassName_,
      DamageDefName, DormancyInfo(Mon.Model)]);
    { idActor::Damage: gibbed when taken past -20 by a gibbing def ("gib"
      on the damage def and the monster both); every pistol and fist kill
      of a zombie gibbed it (env CD3_GIB_RULE=old: either) }
    if GetEnvironmentVariable('CD3_GIB_RULE') = 'old' then
      Gib := Info.Gib or (Mon.Health < -20)
    else
      Gib := Info.Gib and (Mon.Health < -20);
    Gib := Gib and
      Mon.Model.Entity.BoolValue('gib', (Mon.Model.EntityDef <> nil) and
        (StrToIntDef(Mon.Model.EntityDef.Values['gib'], 0) <> 0));
    if Gib then
      GibMonster(Mon, Direction, DamageDefName)
    else
    begin
      MonsterSound(Mon, 'snd_death');
      if Mon.Actor = nil then
        Mon.Model.Instance.PlayAnim('idle', False);
      if not MonsterDeathModel(Mon) then
        MonsterRagdoll(Mon, Direction);
    end;
    Inc(Kills);
    Message('Killed ' + Mon.Model.Entity.Name);
    MonsterKilledTargets(Mon);
  end else
    Pain := MonsterPain(Mon, Damage);
  if Mon.Actor <> nil then
    ActorDamaged(Mon.Actor, Mon.Health <= 0, Pain);
end;

procedure TD3Game.UpdateBurns;
var
  A: TD3Actor;
  I, J: Integer;
  Ctx: TD3ExprContext;
  M: TD3Material;
  App: TAppearanceNode;
begin
  { the burn-away stages' alphaTest (0.05 + 0.3 * (time - parm7): the
    skin goes in about 3 s) }
  for A in FActors do
  begin
    if (Length(A.BurnMeshes) = 0) or (A.Model.Instance = nil) then
      Continue;
    Ctx := Default(TD3ExprContext);
    Ctx.Time := FTime;
    Ctx.Parms[7] := A.BurnTime;
    for J := 0 to High(A.BurnMeshes) do
    begin
      I := A.BurnMeshes[J];
      if I > High(A.Model.Instance.MeshShapes) then
        Continue;
      M := Decls.Material(A.Model.Instance.MeshMaterials[I]);
      { a uniform, not the appearance's AlphaCutoff: CGE writes that into
        the shader code, so each frame of a burn linked new programs for
        every burning mesh (thousands in a fight in hell1) }
      if (M.BurnAlphaTest <> nil) and (J <= High(A.BurnCutoffs)) and (A.BurnCutoffs[J] <> nil) then
        A.BurnCutoffs[J].Send(EnsureRange(M.BurnAlphaTest.Eval(Ctx), 0.001, 2));
      if (M.BurnEdgeAlphaTest <> nil) and (J <= High(A.BurnEdgeCutoffs)) and (A.BurnEdgeCutoffs[J] <> nil) then
        A.BurnEdgeCutoffs[J].Send(EnsureRange(M.BurnEdgeAlphaTest.Eval(Ctx), 0.001, 2));
    end;
  end;
end;

procedure TD3Game.ActorBurn(const A: TD3Actor);
var
  Value, Particle, JointName: String;
  P: TVector3;
  Dash, I: Integer;
  Def: TStringList;
  M: TD3Material;
  App, EdgeApp: TAppearanceNode;
  Edge: TShapeNode;
  Unlit: TUnlitMaterialNode;
  EdgeTex: TImageTextureNode;
  Depth: TDepthModeNode;
  Cutoff, EdgeCutoff: TSFFloat;
begin
  { idAI::Event_Burn: the time of death (the materials' burn-away stages
    use it) and "smoke_burnParticleSystem" ("particle-joint") at that
    joint }
  A.BurnTime := FTime;
  { the skins with a burn-away stage: their diffuse texture gets the
    dissolve image's alpha, alpha tested by the stage's expression
    (UpdateBurns) }
  A.BurnMeshes := nil;
  A.BurnEdges := nil;
  A.BurnCutoffs := nil;
  A.BurnEdgeCutoffs := nil;
  if A.Model.Instance <> nil then
    for I := 0 to High(A.Model.Instance.MeshShapes) do
    begin
      M := Decls.Material(A.Model.Instance.MeshMaterials[I]);
      App := A.Model.Instance.MeshShapes[I].Appearance;
      if (M.BurnAlphaTest = nil) or (M.DiffuseImage = '') or (App = nil) or
         not (App.Material is TMaterialNode) or
         not (TMaterialNode(App.Material).DiffuseTexture is TImageTextureNode) then
        Continue;
      SetDiffuseImage(TImageTextureNode(TMaterialNode(App.Material).DiffuseTexture),
        ImageProgramUrl('castlealphafrom(' + M.DiffuseImage + ',' + M.BurnImage + ')', ikColor));
      App.AlphaMode := amMask;
      App.AlphaCutoff := 0.01;
      BurnEffect(App, Cutoff);
      A.BurnMeshes := Concat(A.BurnMeshes, [I]);
      A.BurnCutoffs := Concat(A.BurnCutoffs, [Cutoff]);
      { the burning edge: the same triangles with the edge stage's map,
        unlit, behind the skin (privatePolygonOffset -1), alpha tested a
        little lower than the skin: it shows where the skin has just gone }
      EdgeApp := nil;
      EdgeCutoff := nil;
      if (M.BurnEdgeAlphaTest <> nil) and (A.Model.Instance.Scene.RootNode <> nil) then
      begin
        Edge := TShapeNode.Create;
        Edge.Geometry := A.Model.Instance.MeshShapes[I].Geometry;
        EdgeApp := TAppearanceNode.Create;
        Unlit := TUnlitMaterialNode.Create;
        EdgeTex := TImageTextureNode.Create;
        EdgeTex.SetUrl([ImageProgramUrl('castlealphafrom(' + M.BurnEdgeImage + ',' + M.BurnEdgeImage + ')', ikColor)]);
        Unlit.EmissiveTexture := EdgeTex;
        EdgeApp.Material := Unlit;
        EdgeApp.AlphaMode := amMask;
        EdgeApp.AlphaCutoff := 0.01;
        BurnEffect(EdgeApp, EdgeCutoff);
        EdgeApp.ShadowCaster := False;
        Depth := TDepthModeNode.Create;
        Depth.DepthFunc := dmfLessEqual;
        Depth.PolygonOffset := Vector2(1, 2);
        EdgeApp.DepthMode := Depth;
        Edge.Appearance := EdgeApp;
        A.Model.Instance.Scene.RootNode.AddChildren(Edge);
      end;
      A.BurnEdges := Concat(A.BurnEdges, [EdgeApp]);
      A.BurnEdgeCutoffs := Concat(A.BurnEdgeCutoffs, [EdgeCutoff]);
    end;
  Def := A.Model.EntityDef;
  Value := A.Model.Entity.Value('smoke_burnParticleSystem');
  if (Value = '') and (Def <> nil) then
    Value := Def.Values['smoke_burnParticleSystem'];
  WritelnLog('Doom3World', '%s burns (%s, %d meshes burn away)', [A.Model.Entity.Name, Value, Length(A.BurnMeshes)]);
  if Value = '' then
    Exit;
  Dash := LastDelimiter('-', Value);
  Particle := Value;
  JointName := '';
  if Dash > 0 then
  begin
    Particle := Copy(Value, 1, Dash - 1);
    JointName := Copy(Value, Dash + 1, MaxInt);
  end;
  P := A.Model.Holder.Translation;
  if (JointName <> '') and (A.Model.Instance <> nil) and A.Model.Instance.JointPosition(JointName, P) then
    P := A.Model.Instance.Scene.LocalToWorld(P);
  EmitSmoke(ChangeFileExt(Particle, ''), A.Model.Entity.Name + ' smoke_burnParticleSystem', P,
    AxisFromDirection(Vector3(0, 0, 1)));
end;

procedure TD3Game.GibMonster(const Mon: TD3Monster; const Direction: TVector3; const DamageDefName: String);
var
  Count: Integer;
begin
  Mon.Gibbed := True;
  Mon.GibTime := FTime;
  MonsterSound(Mon, 'snd_gibbed');
  Count := SpawnGibs(Mon.Model.Entity, Mon.Model.EntityDef, Mon.Center, Direction);
  { the body shrivels away (UpdateMonster), nothing to shoot any more }
  Mon.Model.Holder.Pickable := False;
  Mon.Model.Instance.Scene.Pickable := False;
  Mon.Model.Instance.PlayAnim('idle', False);
  WritelnLog('Doom3World', 'Gibbed %s (%s): %d gibs', [Mon.Model.Entity.Name, DamageDefName, Count]);
end;

function TD3Game.SpawnGibs(const E: TD3MapEntity; const Def: TStringList; const Center, Direction: TVector3): Integer;
var
  I: Integer;
  Key, ItemDefName: String;
  ItemDef: TStringList;
  Velocity, Dir: TVector3;
  Gib: TD3Brass;
begin
  { idAFEntity_Gibbable::SpawnGibs: the def_dropGibItemN items fly from
    the center, away from it and along / against the hit, at 75; gone in
    4 seconds (the def_dropGibAF figures aren't done) }
  Result := 0;
  Dir := Direction;
  if not Dir.IsZero then
    Dir := Dir.Normalize;
  for I := 1 to 32 do
  begin
    Key := 'def_dropGibItem' + IntToStr(I);
    ItemDefName := '';
    if E <> nil then
      ItemDefName := E.Value(Key);
    if (ItemDefName = '') and (Def <> nil) then
      ItemDefName := Def.Values[Key];
    if ItemDefName = '' then
      Break;
    ItemDef := Decls.EntityDef(ItemDefName);
    if ItemDef = nil then
    begin
      Unsupported('gib item ' + ItemDefName + ' (no entityDef)');
      Continue;
    end;
    Velocity := Vector3(RandomFloatRange(-1, 1), RandomFloatRange(0, 1), RandomFloatRange(-1, 1));
    if Velocity.IsZero then
      Velocity := Vector3(0, 1, 0);
    Velocity := Velocity.Normalize;
    if I and 1 = 1 then
      Velocity := Velocity + Dir
    else
      Velocity := Velocity - Dir;
    Gib := SpawnDebris(ItemDef, Center + Velocity * 4, Velocity * 75,
      Vector3(RandomFloatRange(-1, 1), RandomFloatRange(-1, 1), RandomFloatRange(-1, 1)) * 360,
      RandomFloatRange(0, 360), 4);
    if Gib <> nil then
    begin
      Gib.Kind := 'Gib';
      Inc(Result);
    end;
  end;
  if (E <> nil) and (Result = 0) and (E.Value('def_dropGibAF1') <> '') then
    Unsupported('gib articulated figures (def_dropGibAF)');
end;

function TD3Game.SpawnDebris(const Def: TStringList; const Position, Velocity, AngularVelocity: TVector3;
  const Yaw, Fuse: Single): TD3Brass;
const
  { idDebris' at most (older ones go first) }
  MaxDebris = 64;
var
  Model: TD3StaticModel;
  B: TD3Brass;
begin
  Result := nil;
  Model := nil;
  if (Def <> nil) and IsStaticModelPath(Def.Values['model']) then
    Model := StaticModels.Model(Def.Values['model']);
  if Model = nil then
    Exit;
  B := TD3Brass.Create;
  B.Kind := 'Brass';
  B.Holder := TCastleTransform.Create(nil);
  B.Holder.SetTransient;
  B.Holder.Collides := False;
  B.Holder.Pickable := False;
  B.Scene := TD3Scene.Create(nil);
  B.Scene.SetTransient;
  B.Scene.Load(Model.BuildNode(Def.Values['skin'], nil), True);
  B.Scene.Collides := False;
  B.Scene.Pickable := False;
  B.Scene.CastShadows := False;
  B.Holder.Add(B.Scene);
  FMap.Add(B.Holder);
  B.Position := Position;
  B.Velocity := Velocity;
  B.Angles := Vector3(0, Yaw, 0);
  B.AngularVelocity := AngularVelocity;
  if Fuse > 0 then
    B.FuseEnd := FTime + Fuse
  else
    B.FuseEnd := FTime + StrToFloatDef(Def.Values['fuse'], 3, DefaultFormatSettings);
  B.Bounce := StrToFloatDef(Def.Values['bouncyness'], 0.6, DefaultFormatSettings);
  B.BounceSound := Def.Values['snd_bounce'];
  if Def.Values['smoke_trail'] <> '' then
  begin
    B.Trail := AddEmitter(Def.Values['smoke_trail'], CgeToD3(Position), AxisFromDirection(Vector3(0, 0, 1)),
      False, B.Kind + ' smoke_trail');
    { kept while the debris points at it (see the projectiles' smoke_fly) }
    if B.Trail <> nil then
      B.Trail.Persistent := True;
  end;
  B.Holder.Translation := B.Position;
  SetD3Rotation(B.Holder, AnglesMatrix(B.Angles));
  if FBrass.Count >= MaxDebris then
    FBrass.Delete(0);
  FBrass.Add(B);
  Result := B;
end;

procedure TD3Game.LaunchPlayerProjectiles(const W: TD3Weapon; const Count: Integer;
  const Spread, FuseOffset, LaunchPower, DamagePower: Single);
var
  Def: TStringList;
  Axis: TMatrix3;
  Fwd, Left, Up, Dir: TVector3;
  Ang, Spin, Speed: Single;
  I, Avail: Integer;
  P: TD3Projectile;
begin
  if W.ProjectileDef = '' then
  begin
    Unsupported('weapon without def_projectile: ' + W.DefName);
    Exit;
  end;
  { out of ammo, or the clip is empty }
  Avail := HasAmmo(W.AmmoType, W.AmmoRequired);
  if (Avail = 0) or ((W.ClipSize <> 0) and (Clip[W.Slot] <= 0)) then
    Exit;
  UseAmmo(W.AmmoType, W.AmmoRequired);
  if (W.ClipSize > 0) and (W.AmmoRequired > 0) then
    Dec(Clip[W.Slot]);
  FAttackPulse := 0;
  SinceFire := 0;
  Inc(W.Shots);
  { the muzzle kick adds up for repeated shots, the flash shows }
  if W.KickEndTime < FTime then
    W.KickEndTime := FTime;
  W.KickEndTime := Min(W.KickEndTime + W.KickTime, FTime + W.KickMaxTime);
  W.FlashStart := FTime;
  { smoke_muzzle: a puff at the muzzle }
  if W.Def.Values['smoke_muzzle'] <> '' then
  begin
    Axis := PlayerViewAxis;
    Fwd := D3ToCge(Vector3(Axis.Data[0, 0], Axis.Data[0, 1], Axis.Data[0, 2]));
    if ThirdPersonActive and (W.World <> nil) then
      Up := FlashPosition(W.World, Fwd, W.WorldHolder.WorldTranslation)
    else
    if W.View <> nil then
      Up := FlashPosition(W.View, Fwd, FPlayerEye + Fwd * 24)
    else
      Up := FPlayerEye + Fwd * 24;
    EmitSmoke(W.Def.Values['smoke_muzzle'], W.DefName + ' smoke_muzzle', Up, Axis);
  end;
  { idWeapon::Event_LaunchProjectiles: brass after ejectBrassDelay }
  if W.BrassDef <> '' then
    FBrassDue := FTime + W.BrassDelay;
  Def := Decls.EntityDef(W.ProjectileDef);
  Speed := 1000;
  if Def <> nil then
    Speed := ParseVector3(Def.Values['velocity'], Vector3(1000, 0, 0)).Length;
  Speed := Speed * LaunchPower;
  Axis := PlayerViewAxis;
  Fwd := Vector3(Axis.Data[0, 0], Axis.Data[0, 1], Axis.Data[0, 2]);
  Left := Vector3(Axis.Data[1, 0], Axis.Data[1, 1], Axis.Data[1, 2]);
  Up := Vector3(Axis.Data[2, 0], Axis.Data[2, 1], Axis.Data[2, 2]);
  for I := 1 to Max(1, Count) do
  begin
    { spread: a random direction within the cone }
    Ang := Sin(DegToRad(Spread) * Random);
    Spin := 2 * Pi * Random;
    Dir := (Fwd + Up * (Ang * Sin(Spin)) - Left * (Ang * Cos(Spin))).Normalize;
    if (I = 1) and (W.HeldProjectile <> nil) then
    begin
      { the projectile made by createProjectile flies now }
      P := W.HeldProjectile;
      W.HeldProjectile := nil;
      P.HeldByWeapon := nil;
      P.Position := FPlayerEye + D3ToCge(Fwd) * 2;
      P.Velocity := D3ToCge(Dir) * Speed;
      P.Speed := Speed;
      P.Pitch := D3DirPitch(Dir);
      P.Yaw := D3DirYaw(Dir);
      WritelnLog('Doom3World', 'Weapon %s launches its held %s', [W.DefName, W.ProjectileDef]);
    end else
      P := SpawnProjectile(W.ProjectileDef, 'player', FPlayerEye + D3ToCge(Fwd) * 2, D3ToCge(Dir) * Speed);
    if P = nil then
      Continue;
    P.FromPlayer := True;
    P.Damage := Round(P.Damage * DamagePower);
    { berserk: PowerUpModifier( PROJECTILE_DAMAGE ) }
    if PowerUpActive(PowerupBerserk) then
      P.Damage := P.Damage * 2;
    P.Fuse := P.Fuse - FuseOffset;
  end;
  FPlayerFired := True;
  { wake up nearby monsters (idWeapon::Event_LaunchProjectiles) }
  if (W.Def = nil) or (W.Def.Values['silent_fire'] = '') or (W.Def.Values['silent_fire'] = '0') then
    AlertAI(PlayerHandle);
  WritelnLog('Doom3World', 'Weapon %s fires %d (clip %d, ammo %d)',
    [W.DefName, Max(1, Count), Clip[W.Slot], AmmoCount(W.AmmoType)]);
end;

function TD3Game.WeaponMelee(const W: TD3Weapon): Boolean;
var
  SurfType: String;
  Def: TStringList;
  Dir: TVector3;
  WallDist, MonDist, Reach: Single;
  Mon: TD3Monster;
  Damage: Integer;
begin
  Result := False;
  FAttackPulse := 0;
  Def := Decls.EntityDef(W.MeleeDef);
  if Def = nil then
  begin
    Unsupported('weapon without def_melee: ' + W.DefName);
    Exit;
  end;
  Inc(W.Shots);
  Dir := D3ToCge(Vector3(PlayerViewAxis.Data[0, 0], PlayerViewAxis.Data[0, 1], PlayerViewAxis.Data[0, 2]));
  { berserk: twice as far (PowerUpModifier( MELEE_DISTANCE )), 30 times
    the damage (MELEE_DAMAGE) }
  Reach := W.MeleeDistance;
  if PowerUpActive(PowerupBerserk) then
    Reach := Reach * 2;
  if FMap.World.WorldRayCast(FPlayerEye, Dir, WallDist) = nil then
    WallDist := Reach;
  Mon := RayMonster(FPlayerEye, Dir, Min(WallDist, Reach), MonDist);
  if Mon <> nil then
  begin
    Damage := StrToIntDef(Def.Values['damage'], 10);
    if PowerUpActive(PowerupBerserk) then
      Damage := Damage * 30;
    WritelnLog('Doom3World', 'Weapon %s hits %s (%d)', [W.DefName, Mon.Model.Entity.Name, Damage]);
    DamageMonsterAt(Mon, Damage, W.MeleeDef, Dir, FPlayerEye + Dir * MonDist, True);
    { the damage def's snd_<surface type> (idAnimatedEntity::AddDamageEffect) }
    SurfType := EmitWound(Mon.Model.Entity, Mon.Model.EntityDef, FPlayerEye + Dir * MonDist, -Dir);
    if Def.Values['snd_' + SurfType] <> '' then
      PlaySoundAt(Def.Values['snd_' + SurfType], FPlayerEye + Dir * MonDist)
    else
      PlaySoundAt(Def.Values['snd_flesh'], FPlayerEye + Dir * MonDist);
    Result := True;
  end else
  if WallDist < Reach then
  begin
    PlaySoundAt(Def.Values['snd_hit'], FPlayerEye + Dir * WallDist);
    { a moveable: pushed (idWeapon::Event_Melee's ApplyImpulse of "push") }
    if StrToFloatDef(Def.Values['push'], 0, DefaultFormatSettings) > 0 then
      PushMoveableAt(FPlayerEye + Dir * WallDist, Dir * StrToFloatDef(Def.Values['push'], 0, DefaultFormatSettings));
    DamageMiscAt(FPlayerEye + Dir * WallDist, StrToIntDef(Def.Values['damage'], 10), W.MeleeDef);
  end
  else
    PlaySoundAt(Def.Values['snd_miss'], FPlayerEye);
end;

function TD3Game.WeaponHudText: String;
var
  Name: String;
  W: TD3Weapon;
begin
  W := FWeapon;
  if (W = nil) or not W.Scripted then
    Exit('PISTOL');
  Name := UpperCase(LangString(W.Def.Values['inv_name']));
  if Name = '' then
    Name := UpperCase(W.DefName);
  if W.AmmoType = '' then
    Result := Name
  else
  if W.ClipSize > 0 then
    Result := Format('%s  %d / %d', [Name, Clip[W.Slot], Max(0, AmmoCount(W.AmmoType) - Clip[W.Slot])])
  else
    Result := Format('%s  %d', [Name, AmmoCount(W.AmmoType)]);
end;

procedure TD3Game.ThrowMoveable(const M: TD3Moveable; const Velocity: TVector3);
begin
  M.Velocity := Velocity;
  M.AtRest := False;
  M.CanDamage := True;
  M.DamageUntil := FTime + 2.5;
end;

function TD3Game.BallisticDir(const From, Target: TVector3; const Speed, Gravity: Single;
  out Dir: TVector3): Boolean;
var
  Horiz: TVector3;
  D, H, V2, Root, Angle: Single;
begin
  Dir := Target - From;
  if Dir.IsZero then
  begin
    Dir := Vector3(1, 0, 0);
    Exit(True);
  end;
  Dir := Dir.Normalize;
  if Gravity <= 0 then
    Exit(True);
  Horiz := Vector3(Target.X - From.X, Target.Y - From.Y, 0);
  D := Horiz.Length;
  H := Target.Z - From.Z;
  V2 := Sqr(Speed);
  Root := Sqr(V2) - Gravity * (Gravity * Sqr(D) + 2 * H * V2);
  if (Root < 0) or (D < 1) then
    Exit(False);
  Angle := ArcTan((V2 - Sqrt(Root)) / (Gravity * D));
  Dir := Horiz / D * Cos(Angle) + Vector3(0, 0, Sin(Angle));
  Result := True;
end;

procedure TD3Game.UpdateMoveables(const SecondsPassed: Single);
const
  MaxStep = 1 / 60;
var
  Steps, I: Integer;
  M: TD3Moveable;
begin
  for M in FMoveables do
    if M.DropPending then
    begin
      DropMoveablesToFloor;
      Break;
    end;
  { in steps of at most 1/60 s, like UpdateBrass: with long frames one
    step's gravity bent a throw under the player }
  Steps := Max(1, Ceil(SecondsPassed / MaxStep));
  for I := 1 to Steps do
    UpdateMoveablesStep(SecondsPassed / Steps);
  UpdateMoveableStanding;
end;

function TransformSegmentCollision(const T: TCastleTransform; const A, B: TVector3): Boolean; forward;

procedure TD3Game.DropMoveablesToFloor;
const
  { idPhysics_RigidBody::DropToFloorAndRest's sweep each frame }
  Reach = 128;
  MaxPasses = 40;
var
  M, O: TD3Moveable;
  Center, HalfW, Offset, OC, OH: TVector3;
  HitDist, CornerDist, Gap, Down, Lo, Hi, Mid: Single;
  Corner, Pass, Moved, Dropped, Step: Integer;
  WasPickable, Any: Boolean;
  B: TD3BrushEntity;
  Column: TBox3D;
  Top: TVector3;
begin
  { Doom 3 sweeps each body's clip model down 128 a frame, in the entities'
    order, until it touches something (the world or another body): then it
    rests there, even when what it touches drops away later. Here every
    frame's sweep at once, pass by pass. }
  Dropped := 0;
  for Pass := 1 to MaxPasses do
  begin
    Any := False;
    for M in FMoveables do
    begin
      if not M.DropPending then
        Continue;
      if M.Brush.Hidden or (M.Brush.Scene = nil) or (FindBinding(M.Brush.Scene) <> nil) then
      begin
        M.DropPending := False;
        Continue;
      end;
      Center := M.Center;
      HalfW := M.WorldHalfSize;
      HitDist := MaxSingle;
      WasPickable := M.Brush.Scene.Pickable;
      M.Brush.Scene.Pickable := False;
      try
        for Corner := 0 to 4 do
        begin
          Offset := TVector3.Zero;
          if Corner > 0 then
          begin
            Offset.X := HalfW.X * 0.9 * (1 - 2 * ((Corner - 1) and 1));
            Offset.Y := HalfW.Y * 0.9 * (1 - 2 * ((Corner - 1) shr 1));
          end;
          if MapRay(D3ToCge(Center + Offset), D3ToCge(Vector3(0, 0, -1)),
               Reach + HalfW.Z + 1, CornerDist) and (CornerDist < HitDist) then
            HitDist := CornerDist;
        end;
      finally
        M.Brush.Scene.Pickable := WasPickable;
      end;
      { clip only brush entities (a shelf's full_clip brushes): not
        pickable, they collide; how far, by halving }
      Column := TBox3D.Empty;
      Column.Include(D3ToCge(Center + Vector3(-HalfW.X, -HalfW.Y, HalfW.Z)));
      Column.Include(D3ToCge(Center + Vector3(HalfW.X, HalfW.Y, -HalfW.Z - Reach)));
      for B in FMap.Brushes do
      begin
        if (B.Scene = nil) or B.Hidden or B.Scene.Pickable or not B.Scene.Collides or
           (B = M.Brush) or not B.Scene.Exists or not Column.Collision(B.Scene.WorldBoundingBox) then
          Continue;
        for Corner := 0 to 4 do
        begin
          Offset := TVector3.Zero;
          if Corner > 0 then
          begin
            Offset.X := HalfW.X * 0.9 * (1 - 2 * ((Corner - 1) and 1));
            Offset.Y := HalfW.Y * 0.9 * (1 - 2 * ((Corner - 1) shr 1));
          end;
          Top := Center + Offset;
          Hi := Min(HitDist, Reach + HalfW.Z + 1);
          if not TransformSegmentCollision(B.Scene, D3ToCge(Top), D3ToCge(Top - Vector3(0, 0, Hi))) then
            Continue;
          Lo := 0;
          for Step := 1 to 12 do
          begin
            Mid := (Lo + Hi) / 2;
            if TransformSegmentCollision(B.Scene, D3ToCge(Top), D3ToCge(Top - Vector3(0, 0, Mid))) then
              Hi := Mid
            else
              Lo := Mid;
          end;
          HitDist := Min(HitDist, Lo);
        end;
      end;
      for O in FMoveables do
      begin
        if (O = M) or O.Brush.Hidden or (O.Brush.Scene = nil) then
          Continue;
        OC := O.Center;
        OH := O.WorldHalfSize;
        if (Abs(OC.X - Center.X) >= OH.X + HalfW.X - 0.5) or
           (Abs(OC.Y - Center.Y) >= OH.Y + HalfW.Y - 0.5) then
          Continue;
        Gap := (Center.Z - OC.Z) - (HalfW.Z + OH.Z);
        if (Gap < -2) or (Gap > Reach) then
          Continue;
        HitDist := Min(HitDist, Max(0, Gap) + HalfW.Z);
      end;
      Down := Min(Reach, HitDist - HalfW.Z);
      if Down <= 0.25 then
      begin
        { touching (or in) something: at rest where it is }
        M.DropPending := False;
        Continue;
      end;
      Center.Z := Center.Z - Down;
      M.Brush.Scene.Translation := D3ToCge(Center - M.Turned(M.CenterOffset));
      Any := True;
      if Down < Reach then
      begin
        M.DropPending := False;
        Inc(Dropped);
      end;
    end;
    if not Any then
      Break;
  end;
  Moved := 0;
  for M in FMoveables do
    if M.DropPending then
    begin
      { nothing under it within the passes: it falls }
      M.DropPending := False;
      M.AtRest := False;
      Inc(Moved);
    end;
  WritelnLog('Doom3World', 'Moveables dropped to the floor: %d (%d left falling)', [Dropped, Moved]);
end;

function TD3Game.StoodMoveableTop(out Top: Single): Boolean;
var
  M: TD3Moveable;
  Z: Single;
begin
  Result := False;
  Top := 0;
  for M in FMoveables do
    if M.StoodOn and (M.Brush.Scene <> nil) then
    begin
      Z := M.Center.Z + M.WorldHalfSize.Z;
      if not Result or (Z > Top) then
        Top := Z;
      Result := True;
    end;
end;

procedure TD3Game.UpdateMoveableStanding;
const
  HalfWidth = 16;
var
  M: TD3Moveable;
  It: TD3Item;
  Feet, C, H: TVector3;
  Stand: Boolean;
begin
  if MoveablesStand < 0 then
    MoveablesStand := Ord(GetEnvironmentVariable('CD3_MOVEABLES_STAND') <> '0');
  if MoveablesStand = 0 then
    Exit;
  Feet := CgeToD3(PlayerFeet);
  for M in FMoveables do
  begin
    if M.Brush.Scene = nil then
      Continue;
    Stand := False;
    if not M.Brush.Hidden and (M <> FGrabbed) and not PlayerDead then
    begin
      C := M.Center;
      H := M.WorldHalfSize;
      { its top at or under the feet (a little into it: the landing's
        frame), the feet's box over it }
      Stand := (Feet.Z >= C.Z + H.Z - IfThen(M.StoodOn, 24, 4)) and (Feet.Z < C.Z + H.Z + 128) and
        (Abs(C.X - Feet.X) < H.X + HalfWidth) and (Abs(C.Y - Feet.Y) < H.Y + HalfWidth);
      if Stand and not M.StoodOn then
      begin
        for It in FItems do
          if It.Moveable = M then
            Stand := False;
        if Stand and (FindBinding(M.Brush.Scene) <> nil) then
          Stand := False;
      end;
    end;
    if Stand <> M.StoodOn then
    begin
      M.StoodOn := Stand;
      M.Brush.Scene.Collides := Stand;
      if Stand and (FTime >= M.BlockLogTime) then
      begin
        M.BlockLogTime := FTime + 3;
        WritelnLog('Doom3World', 'Player stands on %s (its top at %.0f)',
          [M.Brush.Entity.Name, C.Z + H.Z]);
      end;
    end;
  end;
end;

procedure TD3Game.ActivateMoveable(const M: TD3Moveable);
var
  E: TD3MapEntity;
  Delay: Single;
begin
  E := M.Brush.Entity;
  M.AtRest := False;
  M.VelocityAt := 0;
  M.AngVelAt := 0;
  Delay := E.FloatValue('init_velocityDelay', 0);
  if Delay <= 0 then
    M.Velocity := E.VectorValue('init_velocity', TVector3.Zero)
  else
  begin
    M.VelocityAt := FTime + Delay;
    M.VelocityThen := E.VectorValue('init_velocity', TVector3.Zero);
  end;
  Delay := E.FloatValue('init_avelocityDelay', 0);
  if Delay <= 0 then
    M.AngVel := E.VectorValue('init_avelocity', TVector3.Zero)
  else
  begin
    M.AngVelAt := FTime + Delay;
    M.AngVelThen := E.VectorValue('init_avelocity', TVector3.Zero);
  end;
end;

procedure TD3Game.TurnMoveable(const M: TD3Moveable; const Rot: TVector3);
var
  Angle: Single;
  Q: TQuaternion;
  C: TVector3;
begin
  Angle := Rot.Length;
  if Angle < 1e-6 then
    Exit;
  C := M.Center;
  Q := QuatFromAxisAngle(D3ToCge(Rot / Angle), Angle) * QuatFromAxisAngle(M.Brush.Scene.Rotation, True);
  M.Brush.Scene.Rotation := Q.Normalize.ToAxisAngle;
  M.Brush.Scene.Translation := D3ToCge(C - M.Turned(M.CenterOffset));
end;

function TD3Game.MoveableContact(const M: TD3Moveable; const Dir: TVector3): TVector3;
var
  I, N: Integer;
  P: TVector3;
  D, Best: Single;
  Corners: array [0..7] of TVector3;
begin
  { where its box meets a surface ahead along Dir (from its center): the
    middle of its corners furthest along Dir (a face's middle when a face
    meets it squarely, then no spin) }
  Best := -MaxSingle;
  for I := 0 to 7 do
  begin
    P := Vector3(M.HalfSize.X * (1 - 2 * (I and 1)), M.HalfSize.Y * (1 - (I and 2)),
      M.HalfSize.Z * (1 - (I and 4) div 2));
    Corners[I] := M.Turned(P);
    Best := Max(Best, TVector3.DotProduct(Corners[I], Dir));
  end;
  Result := TVector3.Zero;
  N := 0;
  for I := 0 to 7 do
  begin
    D := TVector3.DotProduct(Corners[I], Dir);
    if D >= Best - 0.5 then
    begin
      Result := Result + Corners[I];
      Inc(N);
    end;
  end;
  Result := Result / N;
end;

procedure TD3Game.SettleMoveable(const M: TD3Moveable; const SecondsPassed: Single);
const
  AxisNames: array [0..5] of String = ('+x', '+y', '+z', '-x', '-y', '-z');
var
  Axis: Integer;
  Angle: Single;
  A, RotAxis, C: TVector3;
begin
  { idPhysics_RigidBody tips it over its edge onto a face: here it turns
    about its center onto the face nearest the floor, faster the further it
    has to go, its lowest point kept on the floor }
  Axis := M.NearestUpAxis(Angle);
  if Angle < 0.01 then
  begin
    M.Settling := False;
    M.AtRest := True;
    M.Velocity := TVector3.Zero;
    M.AngVel := TVector3.Zero;
    if Axis <> M.UpAxis then
      WritelnLog('Doom3World', '%s tips over: at rest with its %s axis up, at %s',
        [M.Brush.Entity.Name, AxisNames[Axis], M.Origin.ToString]);
    M.UpAxis := Axis;
    Exit;
  end;
  A := TVector3.Zero;
  A.Data[Axis mod 3] := 1 - 2 * (Axis div 3);
  A := M.Turned(A);
  RotAxis := TVector3.CrossProduct(A, Vector3(0, 0, 1));
  if RotAxis.Length < 1e-6 then
    RotAxis := Vector3(1, 0, 0)
  else
    RotAxis := RotAxis.Normalize;
  TurnMoveable(M, RotAxis * Min(Angle, (1.5 + 6 * Angle) * SecondsPassed));
  C := M.Center;
  C.Z := M.SettleFloor + M.WorldHalfSize.Z;
  M.Brush.Scene.Translation := D3ToCge(C - M.Turned(M.CenterOffset));
end;

procedure TD3Game.UpdateMoveablesStep(const SecondsPassed: Single);
const
  Gravity = 1066;
  { at most this spin (radians a second) }
  MaxSpin = 25;
var
  M: TD3Moveable;
  HalfW, Contact, Roll, Impulse: TVector3;
  Inertia, FloorDist, ContactSpeed: Single;
  Center, Step, Dir, Feet, ToPlayer: TVector3;
  Len, Extent, HitDist, Speed, F, Radius, D, CornerDist: Single;
  Offset: TVector3;
  DamageDef: TStringList;
  Damage, Axis, Corner, A1, A2: Integer;
  WasPickable, OnFloor: Boolean;
  O, HitOther: TD3Moveable;
  OC, OH: TVector3;
  Gap, Rel, Push, OtherSpeed: Single;
begin
  if MoveablesCollide < 0 then
    MoveablesCollide := Ord(GetEnvironmentVariable('CD3_MOVEABLES_COLLIDE') <> '0');
  Feet := CgeToD3(PlayerFeet);
  for M in FMoveables do
  begin
    if M.Brush.Hidden or (M.Brush.Scene = nil) then
      Continue;
    { bound (carried): it follows its master; let go, it falls }
    if FindBinding(M.Brush.Scene) <> nil then
    begin
      M.WasBound := True;
      Continue;
    end;
    if M.WasBound then
    begin
      M.WasBound := False;
      M.AtRest := False;
    end;
    if (M.DamageUntil > 0) and (FTime >= M.DamageUntil) then
    begin
      M.CanDamage := False;
      M.DamageUntil := 0;
    end;
    if (M.VelocityAt > 0) and (FTime >= M.VelocityAt) then
    begin
      M.VelocityAt := 0;
      M.Velocity := M.VelocityThen;
      M.AtRest := False;
      M.Settling := False;
    end;
    if (M.AngVelAt > 0) and (FTime >= M.AngVelAt) then
    begin
      M.AngVelAt := 0;
      M.AngVel := M.AngVelThen;
      M.AtRest := False;
      M.Settling := False;
    end;
    if M.AtRest then
      Continue;
    { held by the grabber: it holds it still (idGrabber's damping) }
    if M = FGrabbed then
    begin
      M.AngVel := TVector3.Zero;
      M.Settling := False;
    end;
    if M.Settling then
    begin
      { pushed meanwhile: it moves again }
      if M.Velocity.Length > 30 then
        M.Settling := False
      else
      begin
        M.Velocity := TVector3.Zero;
        SettleMoveable(M, SecondsPassed);
        Continue;
      end;
    end;
    M.Velocity.Z := M.Velocity.Z - Gravity * SecondsPassed;
    Center := M.Center;
    HalfW := M.WorldHalfSize;
    { a box's moment of inertia over its mass, about any axis (roughly) }
    Inertia := Max(16, 2 / 9 * M.HalfSize.LengthSqr);
    Step := M.Velocity * SecondsPassed;
    Len := Step.Length;
    if Len < 0.0001 then
      Continue;
    Speed := M.Velocity.Length;
    Radius := Max(HalfW.X, HalfW.Y);
    { the player, anywhere along the step (idMoveable::Collide: damage
      scaled by the speed) }
    ToPlayer := Vector3(Feet.X - Center.X, Feet.Y - Center.Y, 0);
    { (not what the player holds or just threw with the grabber) }
    if not PlayerDead and (M <> FGrabbed) and (M.ThrownUntil <= FTime) and
       (TVector3.DotProduct(M.Velocity, ToPlayer) > 0) and
       (SegmentToPlayerDistance(D3ToCge(Center), D3ToCge(Center + Step), PlayerFeet,
          FPlayerEye) <= Radius + PlayerRadius) then
    begin
      if M.CanDamage and (M.DamageDef <> '') and (Speed > M.MinDamageVelocity) and
         (FTime >= M.NextDamageTime) then
      begin
        F := 1;
        if Speed < M.MaxDamageVelocity then
          F := Sqrt(Speed - M.MinDamageVelocity) / Sqrt(M.MaxDamageVelocity - M.MinDamageVelocity);
        DamageDef := Decls.EntityDef(M.DamageDef);
        if DamageDef <> nil then
        begin
          Damage := Max(1, Round(StrToIntDef(DamageDef.Values['damage'], 10) * F));
          DamagePlayer(Damage, M.DamageDef, M.Velocity);
          WritelnLog('Doom3World', '%s hits the player (%s, %d)', [M.Brush.Entity.Name, M.DamageDef, Damage]);
        end;
        M.NextDamageTime := FTime + 1;
      end;
      { it bounces off }
      M.Velocity := Vector3(-M.Velocity.X * M.Bounce, -M.Velocity.Y * M.Bounce, M.Velocity.Z);
      Continue;
    end;
    { the world, one axis at a time (not its own scene): stopped at the
      surface, that axis bounces (bouncyness); on a floor, friction, and
      slow enough it rests }
    OnFloor := False;
    WasPickable := M.Brush.Scene.Pickable;
    M.Brush.Scene.Pickable := False;
    try
      for Axis := 0 to 2 do
      begin
        D := Step.Data[Axis];
        if D = 0 then
          Continue;
        Dir := TVector3.Zero;
        Dir.Data[Axis] := Sign(D);
        Extent := HalfW.Data[Axis];
        { from its center and near the corners of its side }
        HitDist := MaxSingle;
        for Corner := 0 to 4 do
        begin
          Offset := TVector3.Zero;
          if Corner > 0 then
          begin
            Offset.Data[(Axis + 1) mod 3] := HalfW.Data[(Axis + 1) mod 3] * 0.9 * (1 - 2 * ((Corner - 1) and 1));
            Offset.Data[(Axis + 2) mod 3] := HalfW.Data[(Axis + 2) mod 3] * 0.9 * (1 - 2 * ((Corner - 1) shr 1));
          end;
          { only a hit within the step matters: the scenes near it are asked }
          if MapRay(D3ToCge(Center + Offset), D3ToCge(Dir), Abs(D) + Extent + 1, CornerDist) and
             (CornerDist < HitDist) then
            HitDist := CornerDist;
        end;
        { another moveable's box in the way, no further than the world (the
          rays hit its scene too; not one it already reaches into: maps
          pile them up) }
        HitOther := nil;
        if (MoveablesCollide <> 0) and (M <> FGrabbed) then
        begin
          A1 := (Axis + 1) mod 3;
          A2 := (Axis + 2) mod 3;
          for O in FMoveables do
          begin
            if (O = M) or (O = FGrabbed) or O.Brush.Hidden or (O.Brush.Scene = nil) then
              Continue;
            OC := O.Center;
            if Abs(OC.Data[Axis] - Center.Data[Axis]) > Abs(D) + Extent + 128 then
              Continue;
            OH := O.WorldHalfSize;
            if (Abs(OC.Data[A1] - Center.Data[A1]) >= OH.Data[A1] + HalfW.Data[A1] - 0.5) or
               (Abs(OC.Data[A2] - Center.Data[A2]) >= OH.Data[A2] + HalfW.Data[A2] - 0.5) then
              Continue;
            Gap := (OC.Data[Axis] - Center.Data[Axis]) * Dir.Data[Axis] - (Extent + OH.Data[Axis]);
            if (Gap < -2) or (Gap > Abs(D)) or (Max(0, Gap) + Extent > HitDist + 2) then
              Continue;
            if FindBinding(O.Brush.Scene) <> nil then
              Continue;
            HitDist := Max(0, Gap) + Extent;
            HitOther := O;
          end;
        end;
        if (HitOther <> nil) and ((Axis <> 2) or (Dir.Z > 0)) then
        begin
          { the two exchange their speeds along the axis by their masses
            (bounced by "bouncyness"); a slow touch only stops it }
          D := Sign(D) * Max(0, HitDist - Extent);
          OtherSpeed := 0;
          if not HitOther.AtRest then
            OtherSpeed := HitOther.Velocity.Data[Axis];
          Rel := (M.Velocity.Data[Axis] - OtherSpeed) * Dir.Data[Axis];
          if Rel > 20 then
          begin
            Push := (1 + M.Bounce) * Rel / (1 / Max(1, M.Mass) + 1 / Max(1, HitOther.Mass));
            M.Velocity.Data[Axis] := M.Velocity.Data[Axis] - Dir.Data[Axis] * Push / Max(1, M.Mass);
            if HitOther.AtRest then
            begin
              HitOther.Velocity := TVector3.Zero;
              WakeMoveablesOn(HitOther);
            end;
            HitOther.Velocity.Data[Axis] := OtherSpeed + Dir.Data[Axis] * Push / Max(1, HitOther.Mass);
            HitOther.AtRest := False;
            HitOther.Settling := False;
            if FTime >= M.HitLogTime then
            begin
              M.HitLogTime := FTime + 1;
              WritelnLog('Doom3World', '%s hits %s (%.0f units a second, it goes on at %.0f)',
                [M.Brush.Entity.Name, HitOther.Brush.Entity.Name, Rel,
                 Abs(HitOther.Velocity.Data[Axis])]);
            end;
          end else
          if Rel > 0 then
            M.Velocity.Data[Axis] := OtherSpeed;
        end else
        if HitDist <= Abs(D) + Extent then
        begin
          D := Sign(D) * Max(0, HitDist - Extent);
          { the collision impulse at the corner that hit
            (idPhysics_RigidBody::CollisionImpulse): the contact point's
            speed into the surface, bounced by "bouncyness", over the
            body's effective mass there; it turns the body too (none when
            a face meets the surface squarely: the plain bounce) }
          Contact := MoveableContact(M, Dir);
          ContactSpeed := TVector3.DotProduct(M.Velocity +
            TVector3.CrossProduct(M.AngVel, Contact), Dir);
          if ContactSpeed > 0 then
          begin
            Impulse := -Dir * ((1 + M.Bounce) * ContactSpeed /
              (1 + TVector3.CrossProduct(Contact, Dir).LengthSqr / Inertia));
            M.Velocity := M.Velocity + Impulse;
            M.AngVel := M.AngVel + TVector3.CrossProduct(Contact, Impulse) / Inertia;
          end;
          if (Axis = 2) and (Dir.Z < 0) then
            OnFloor := True;
        end;
        Center.Data[Axis] := Center.Data[Axis] + D;
      end;
      { sliding on a floor, its friction rolls it (its spin goes towards
        rolling without slipping) }
      if OnFloor then
      begin
        Roll := Vector3(-M.Velocity.Y, M.Velocity.X, 0) / Max(4, HalfW.Z);
        M.AngVel.X := M.AngVel.X + (Roll.X - M.AngVel.X) * 0.3;
        M.AngVel.Y := M.AngVel.Y + (Roll.Y - M.AngVel.Y) * 0.3;
        M.AngVel.Z := M.AngVel.Z * 0.9;
      end;
      if M.AngVel.Length > MaxSpin then
        M.AngVel := M.AngVel * (MaxSpin / M.AngVel.Length);
      M.Brush.Scene.Translation := D3ToCge(Center - M.Turned(M.CenterOffset));
      if M.AngVel.Length > 0.001 then
      begin
        TurnMoveable(M, M.AngVel * SecondsPassed);
        { turned, its box can reach into the floor: lifted out }
        Center := M.Center;
        HalfW := M.WorldHalfSize;
        if MapRay(D3ToCge(Center), D3ToCge(Vector3(0, 0, -1)), HalfW.Z + 1, FloorDist) and
           (FloorDist < HalfW.Z) then
          Center.Z := Center.Z + HalfW.Z - FloorDist;
      end;
    finally
      M.Brush.Scene.Pickable := WasPickable;
    end;
    M.Brush.Scene.Translation := D3ToCge(Center - M.Turned(M.CenterOffset));
    { out of the world (it fell through a floor): it stops, like Doom 3's
      rigid bodies (it fell forever, casting rays every step) }
    if FWorldBox.IsEmpty then
      FWorldBox := FMap.BoundingBox;
    if not FWorldBox.IsEmpty and not FWorldBox.Contains(D3ToCge(Center)) then
    begin
      WritelnWarning('Doom3World', '%s moved outside the world bounds at %s', [M.Brush.Entity.Name, Center.ToString]);
      M.Velocity := TVector3.Zero;
      M.AtRest := True;
      Continue;
    end;
    if OnFloor then
    begin
      { a bounce that is only this frame's gravity is lying on the floor }
      if Abs(M.Velocity.Z) <= Gravity * SecondsPassed * M.Bounce + 40 then
        M.Velocity.Z := 0;
      M.Velocity.X := M.Velocity.X * 0.8;
      M.Velocity.Y := M.Velocity.Y * 0.8;
      if (M.Velocity.Length < 30) and (Sqrt(Sqr(M.AngVel.X) + Sqr(M.AngVel.Y)) < 1) then
      begin
        { slow on the floor, not tipping any more: it settles onto a face
          (over or back), then rests }
        M.Velocity := TVector3.Zero;
        M.AngVel := TVector3.Zero;
        M.Settling := True;
        M.SettleFloor := Center.Z - M.WorldHalfSize.Z;
      end;
    end;
  end;
end;

function TD3CombatNode.PlayerInView(const Feet: TVector3): Boolean;
var
  Dir: TVector3;
  Dist: Single;
begin
  { the player's box is 74 high on its feet }
  if (Feet.Z + 74 < MinHeight) or (Feet.Z >= MaxHeight) then
    Exit(False);
  Dir := Feet - Origin;
  Dist := TVector3.DotProduct(Dir, Forward);
  Result := (Dist >= MinDist) and (Dist <= MaxDist) and
    (TVector3.DotProduct(Dir, ConeLeft) >= 0) and (TVector3.DotProduct(Dir, ConeRight) >= 0);
end;

procedure TD3Game.SpawnCombatNode(const E: TD3MapEntity);
var
  N: TD3CombatNode;
  Fov, Yaw, Height: Single;

  function YawDir(const Deg: Single): TVector3;
  begin
    Result := Vector3(Cos(DegToRad(Deg)), Sin(DegToRad(Deg)), 0);
  end;

begin
  { idCombatNode::Spawn }
  N := TD3CombatNode.Create;
  N.Entity := E;
  N.MinDist := E.FloatValue('min', 0);
  N.MaxDist := E.FloatValue('max', 0);
  Height := E.FloatValue('height', 0);
  Fov := E.FloatValue('fov', 60);
  N.Origin := E.Origin + E.VectorValue('offset', TVector3.Zero);
  N.MinHeight := N.Origin.Z - Height * 0.5;
  N.MaxHeight := N.MinHeight + Height;
  Yaw := E.Angle;
  N.Forward := YawDir(Yaw);
  N.ConeLeft := YawDir(Yaw + Fov * 0.5 - 90);
  N.ConeRight := YawDir(Yaw - Fov * 0.5 + 90);
  N.Disabled := E.BoolValue('start_off');
  N.UseOnce := E.BoolValue('use_once');
  FCombatNodes.Add(N);
end;

function TD3Game.CombatNodeOf(const E: TD3MapEntity): TD3CombatNode;
begin
  for Result in FCombatNodes do
    if Result.Entity = E then
      Exit;
  Result := nil;
end;

function TD3Game.AnimMoveClear(const A: TD3Actor; const AnimName: String; const Yaw: Single): Boolean;
var
  Delta, Move, From, Center, Dir, FloorStart: TVector3;
  Radius, Height, Len, FloorDist: Single;
begin
  if not A.Model.Instance.HasAnim(AnimName) then
    Exit(False);
  Delta := A.Model.Instance.AnimMovementDelta(A.Model.Instance.ResolveAnim(AnimName));
  { model space (x forward) turned to Yaw, Doom 3 coordinates }
  Move := Vector3(Delta.X * Cos(DegToRad(Yaw)) - Delta.Y * Sin(DegToRad(Yaw)),
    Delta.X * Sin(DegToRad(Yaw)) + Delta.Y * Cos(DegToRad(Yaw)), 0);
  Len := Move.Length;
  if Len < 0.5 then
    Exit(True);
  Radius := ActorRadius(A);
  Height := ActorHeight(A);
  { idAI::PredictPath: blocked (SE_BLOCKED) or off a ledge
    (SE_ENTER_LEDGE_AREA: the floor drops more than a step) }
  From := A.Model.Holder.Translation;
  Center := From + Vector3(0, Height / 2, 0);
  Dir := D3ToCge(Move / Len);
  if MonsterSegmentCollision(Center, Center + D3ToCge(Move) + Dir * Radius) then
    Exit(False);
  if A.MoveType <> MoveTypeFly then
  begin
    FloorStart := From + D3ToCge(Move) + Vector3(0, 24, 0);
    if not MapRayDown(FloorStart, 24 + 18 + 0.001, FloorDist) then
      Exit(False);
  end;
  Result := True;
end;

procedure TD3Game.SpreadLocations;
var
  Count, I, P, A, Area, Other: Integer;
  Blocked: array of Boolean;
  Seen: array of Boolean;
  Queue: array of Integer;
  QueueHead: Integer;
  Assigned_: array of Boolean;
  E: TD3MapEntity;
  Mover: TD3Mover;
  Name: String;
  Portals: TD3PortalVisibility;
begin
  FLocations := nil;
  if (FMap.MapFile = nil) or (FMap.Portals = nil) then
    Exit;
  Portals := FMap.Portals;
  Count := Portals.AreaCount;
  SetLength(FLocations, Count);
  SetLength(Assigned_, Count);
  { idGameLocal::SpreadLocations runs after spawning: closed doors
    (PS_BLOCK_ALL) and info_locationSeparator (PS_BLOCK_LOCATION) block }
  SetLength(Blocked, Portals.PortalCount);
  for Mover in FMovers do
    if (Mover.Kind = mkDoor) and (Mover.State = dsClosed) then
      for P in Mover.Portals do
        Blocked[P] := True;
  for E in FMap.MapFile.Entities do
    if SameText(E.ClassName_, 'info_locationSeparator') then
    begin
      P := Portals.FindPortal(Box3DAroundPoint(D3ToCge(E.Origin), 32));
      if P >= 0 then
        Blocked[P] := True
      else
        WritelnWarning('Doom3World', 'LocationSeparator "%s" didn''t contact a portal', [E.Name]);
    end;
  for E in FMap.MapFile.Entities do
  begin
    if not SameText(E.ClassName_, 'info_location') then
      Continue;
    { idLocationEntity: "location" defaults to the entity name }
    Name := LowerCase(E.Value('location', E.Name));
    Area := FMap.AreaAt(D3ToCge(E.Origin));
    if (Area < 0) or (Area >= Count) then
    begin
      WritelnLog('Doom3World', 'Location "%s" is not in a valid area', [E.Name]);
      Continue;
    end;
    { like Doom 3: an area an earlier location reached is an overlap }
    if Assigned_[Area] then
    begin
      WritelnWarning('Doom3World', 'Location "%s" overlaps "%s"', [E.Name, FLocations[Area]]);
      Continue;
    end;
    Assigned_[Area] := True;
    FLocations[Area] := Name;
    { flood through the open portals, overwriting what earlier locations
      reached (like Doom 3) }
    Seen := nil;
    SetLength(Seen, Count);
    Seen[Area] := True;
    Queue := [Area];
    QueueHead := 0;
    while QueueHead < Length(Queue) do
    begin
      A := Queue[QueueHead];
      Inc(QueueHead);
      for P := 0 to Portals.PortalCount - 1 do
      begin
        if Blocked[P] then
          Continue;
        if Portals.PortalArea(P, 0) = A then
          Other := Portals.PortalArea(P, 1)
        else
        if Portals.PortalArea(P, 1) = A then
          Other := Portals.PortalArea(P, 0)
        else
          Continue;
        if (Other < 0) or (Other >= Count) or Seen[Other] then
          Continue;
        Seen[Other] := True;
        Queue := Concat(Queue, [Other]);
        Assigned_[Other] := True;
        FLocations[Other] := Name;
      end;
    end;
  end;
  I := 0;
  for A := 0 to Count - 1 do
    if FLocations[A] <> '' then
      Inc(I);
  if I > 0 then
    WritelnLog('Doom3World', 'Locations: %d of %d areas', [I, Count]);
end;

function TD3Game.LocationOfArea(const Area: Integer): String;
begin
  if (Area >= 0) and (Area < Length(FLocations)) then
    Result := FLocations[Area]
  else
    Result := '';
end;

function TD3Game.LocationAt(const P: TVector3): String;
begin
  Result := LocationOfArea(FMap.AreaAt(P));
end;

function TD3Game.RouteStatus(const EntityName: String): String;
var
  E: TD3MapEntity;
  Route: TD3Route;
  Feet, Pos: TVector3;
  I: Integer;
  R: TD3AasReach;
begin
  if FAas = nil then
    Exit('No AAS for this map');
  Feet := CgeToD3(PlayerFeet);
  Result := Format('AAS "%s": the player is in area %d', [FAas.Name, FAas.OriginAreaNum(Feet)]);
  if EntityName = '' then
    Exit;
  E := FindEntity(EntityName);
  if E = nil then
    Exit(Result + ', no entity ' + EntityName);
  Pos := E.Origin;
  for I := 0 to FActors.Count - 1 do
    if FActors[I].Model.Entity = E then
      Pos := CgeToD3(FActors[I].Model.Holder.Translation);
  FillChar(Route, SizeOf(Route), 0);
  Result := Result + Format(', %s in area %d', [EntityName, FAas.OriginAreaNum(Pos)]);
  if FAas.OriginAreaNum(Pos) = FAas.OriginAreaNum(Feet) then
    Exit(Result + ', the same area');
  RouteWaypoint(Route, Pos, Feet);
  if not Route.Found then
    Exit(Result + ', no route');
  Result := Result + Format(', route of %d steps:', [Length(Route.Path)]);
  for I := 0 to High(Route.Path) do
  begin
    R := FAas.Areas[Route.Path[I].Area].Reach[Route.Path[I].Reach];
    Result := Result + Format(' %d->%d (type %d) at %s;', [Route.Path[I].Area, R.ToArea, R.TravelType,
      R.Stop.ToString]);
  end;
end;

type
  { SegmentCollision is protected }
  TTransformAccess = class(TCastleTransform);

{ T's SegmentCollision. The cast to the access class is checked by object
  checks (-CR, debug builds: the CI's unit tests) and fails, as T is not a
  TTransformAccess: they are off here. }
{$push}{$objectchecks off}
function TransformSegmentCollision(const T: TCastleTransform; const A, B: TVector3): Boolean;
begin
  Result := TTransformAccess(T).SegmentCollision(A, B, nil, False);
end;
{$pop}

procedure TD3Game.BroadphaseUpdate;
var
  I: Integer;
  C: TCastleTransform;
  Box: TBox3D;
begin
  if (FBroadTime = FTime) and (FBroadMapCount = FMap.Count) then
    Exit;
  FBroadTime := FTime;
  FBroadMapCount := FMap.Count;
  if Length(FBroadItems) < FMap.Count then
  begin
    SetLength(FBroadItems, FMap.Count + 256);
    SetLength(FBroadIndex, FMap.Count + 256);
    SetLength(FBroadBoxes, FMap.Count + 256);
  end;
  FBroadCount := 0;
  for I := 0 to FMap.Count - 1 do
  begin
    C := FMap[I];
    { what can collide or be picked in this frame (the two collision
      models take turns: MonsterSegmentCollision) }
    if not C.Exists then
      Continue;
    if not (C.Collides or C.Pickable or (C = FMap.MonsterCollision) or (C = FMap.WorldCollision)) then
      Continue;
    Box := C.BoundingBox;
    if Box.IsEmpty then
      Continue;
    FBroadItems[FBroadCount] := Pointer(C);
    FBroadIndex[FBroadCount] := I;
    FBroadBoxes[FBroadCount] := Box;
    Inc(FBroadCount);
  end;
end;

function TD3Game.BroadChild(const K: Integer): TCastleTransform;
var
  I: Integer;
begin
  I := FBroadIndex[K];
  if (I < FMap.Count) and (Pointer(FMap[I]) = FBroadItems[K]) then
    Result := FMap[I]
  else
    Result := nil;
end;

const
  { things move a little within a frame after their boxes were taken }
  BroadMargin = 24;

function BoxesTouch(const A, B: TBox3D): Boolean; inline;
begin
  Result :=
    (A.Data[0].X <= B.Data[1].X) and (B.Data[0].X <= A.Data[1].X) and
    (A.Data[0].Y <= B.Data[1].Y) and (B.Data[0].Y <= A.Data[1].Y) and
    (A.Data[0].Z <= B.Data[1].Z) and (B.Data[0].Z <= A.Data[1].Z);
end;

function TD3Game.MapSegmentCollision(const A, B: TVector3): Boolean;
var
  Root: TCastleAbstractRootTransform;
  I, K: Integer;
  C: TCastleTransform;
  SegBox: TBox3D;
begin
  Root := FMap.World;
  if not Broadphase or (FMap.Parent <> Root) or not (FMap.Exists and FMap.Collides) then
    Exit(Root.WorldSegmentCollision(A, B));
  BroadphaseUpdate;
  SegBox := TBox3D.Empty;
  SegBox.Include(A);
  SegBox.Include(B);
  SegBox := SegBox.Grow(BroadMargin);
  for K := 0 to FBroadCount - 1 do
  begin
    if not BoxesTouch(FBroadBoxes[K], SegBox) then
      Continue;
    C := BroadChild(K);
    { a scene went or came since the boxes were taken: the plain way }
    if C = nil then
      Exit(Root.WorldSegmentCollision(A, B));
    if C.Exists and C.Collides and TransformSegmentCollision(C, A, B) then
      Exit(True);
  end;
  { what is beside the map }
  for I := 0 to Root.Count - 1 do
    if (Root[I] <> FMap) and TransformSegmentCollision(Root[I], A, B) then
      Exit(True);
  Result := False;
end;

function TD3Game.MapRayDown(const Origin: TVector3; const MaxDist: Single; out Dist: Single): Boolean;
begin
  Result := MapRay(Origin, Vector3(0, -1, 0), MaxDist, Dist);
end;

function TD3Game.MapRay(const Origin, Direction: TVector3; const MaxDist: Single; out Dist: Single): Boolean;
var
  R: TRayCollision;
begin
  R := MapRayCollision(Origin, Direction, MaxDist);
  Result := (R <> nil) and (R.Count <> 0) and (R.Distance < MaxDist);
  if Result then
    Dist := R.Distance
  else
    Dist := MaxSingle;
  R.Free;
end;

function TD3Game.MapRayCollision(const Origin, Direction: TVector3; const MaxDist: Single): TRayCollision;
var
  Root: TCastleAbstractRootTransform;
  I, K: Integer;
  C: TCastleTransform;
  RayBox: TBox3D;

  procedure Ask(const T: TCastleTransform);
  var
    R: TRayCollision;
  begin
    R := T.InternalRayCollision(Origin, Direction);
    if R = nil then
      Exit;
    if (R.Count <> 0) and ((Result = nil) or (R.Distance < Result.Distance)) then
    begin
      Result.Free;
      Result := R;
    end else
      R.Free;
  end;

begin
  Result := nil;
  Root := FMap.World;
  if not Broadphase or (FMap.Parent <> Root) or not (FMap.Exists and FMap.Pickable) then
    Exit(Root.WorldRay(Origin, Direction));
  BroadphaseUpdate;
  RayBox := TBox3D.Empty;
  RayBox.Include(Origin);
  RayBox.Include(Origin + Direction * MaxDist);
  RayBox := RayBox.Grow(BroadMargin);
  for K := 0 to FBroadCount - 1 do
  begin
    if not BoxesTouch(FBroadBoxes[K], RayBox) then
      Continue;
    C := BroadChild(K);
    { a scene went or came since the boxes were taken: the plain way }
    if C = nil then
    begin
      FreeAndNil(Result);
      Exit(Root.WorldRay(Origin, Direction));
    end;
    if C.Exists and C.Pickable then
      Ask(C);
  end;
  for I := 0 to Root.Count - 1 do
    if Root[I] <> FMap then
      Ask(Root[I]);
end;

function TD3Game.MonsterSegmentCollision(const A, B: TVector3): Boolean;
var
  WasPlayer: Boolean;
begin
  { MASK_MONSTERSOLID: the collision model's solid and monsterclip
    polygons instead of the player's (solid and playerclip) }
  if (FMap.WorldCollision = nil) or (FMap.MonsterCollision = nil) then
    Exit(MapSegmentCollision(A, B));
  WasPlayer := FMap.WorldCollision.Collides;
  FMap.WorldCollision.Collides := False;
  FMap.MonsterCollision.Collides := True;
  try
    Result := MapSegmentCollision(A, B);
  finally
    FMap.MonsterCollision.Collides := False;
    FMap.WorldCollision.Collides := WasPlayer;
  end;
end;

function TD3Game.CollisionBenchmark(const Eye: TVector3): String;
const
  Count = 300;

  function Run(const Monster: Boolean): Single;
  var
    I: Integer;
    T: TTimerResult;
    B: TVector3;
  begin
    T := Timer;
    for I := 1 to Count do
    begin
      B := Eye + Vector3(8 * Sin(I), 4 * Cos(I * 0.7), 8 * Cos(I));
      if Monster then
        MonsterSegmentCollision(Eye, B)
      else
        FMap.World.WorldSegmentCollision(Eye, B);
    end;
    Result := TimerSeconds(Timer, T) * 1000000 / Count;
  end;

var
  All, Monster, Others, Without: Single;
  WasWorld: Boolean;
  I, Colliding: Integer;
  Child: TCastleTransform;
begin
  { the colliding children around the eye, and what each costs }
  Colliding := 0;
  All := Run(False);
  for I := 0 to FMap.Count - 1 do
  begin
    Child := FMap.Items[I];
    if not (Child.Exists and Child.Collides) then
      Continue;
    Inc(Colliding);
    if not Child.WorldBoundingBox.Contains(Eye) then
      Continue;
    Child.Collides := False;
    Without := Run(False);
    Child.Collides := True;
    WritelnLog('Benchmark', 'Colliding child "%s" (%s) around the eye: %.0f us of %.0f',
      [Child.Name, Child.ClassName, All - Without, All]);
  end;
  WritelnLog('Benchmark', '%d of the map''s %d children collide', [Colliding, FMap.Count]);
  Monster := Run(True);
  Others := 0;
  if FMap.WorldCollision <> nil then
  begin
    WasWorld := FMap.WorldCollision.Collides;
    FMap.WorldCollision.Collides := False;
    Others := Run(False);
    FMap.WorldCollision.Collides := WasWorld;
  end;
  Result := Format('Segment collision (12 units, %d runs): %.0f us against the world, %.0f us for monsters, %.0f us without the collision model',
    [Count, All, Monster, Others]);
end;

function TD3Game.WalkStep(const ME: TD3ModelEntity; const Mon: TD3Monster; const From, Step: TVector3;
  const Radius, Height: Single): TVector3;
var
  Blocked: Boolean;
  P: TVector3;
begin
  if MonsterStep(ME, Mon, CgeToD3(From), CgeToD3(Step), False, P, Blocked) then
    Result := D3ToCge(P)
  else
    Result := StepTowards(From, Step, Radius, Height);
  if (Mon <> nil) and not Step.IsPerfectlyZero and (PointsDistanceSqr(From, Result) < Sqr(0.01)) then
    Mon.Pushed := True;
end;

function TD3Game.StepTowards(const From, Step: TVector3; const Radius, Height: Single): TVector3;
var
  NewPos, Center, FloorStart: TVector3;
  FloorDist: Single;
  Hit: TCastleTransform;
begin
  { CGE coordinates: From is the feet }
  if Step.IsZero then
    Exit(From);
  Center := From + Vector3(0, Height / 2, 0);
  NewPos := From + Step;
  { blocked by a wall, a closed door or monster clip? try sliding along one axis }
  if MonsterSegmentCollision(Center, NewPos + Vector3(0, Height / 2, 0) +
    Step.Normalize * Radius) then
  begin
    NewPos := From + Vector3(Step.X, 0, 0);
    if MonsterSegmentCollision(Center, NewPos + Vector3(0, Height / 2, 0) +
      Vector3(Sign(Step.X) * Radius, 0, 0)) then
    begin
      NewPos := From + Vector3(0, 0, Step.Z);
      if MonsterSegmentCollision(Center, NewPos + Vector3(0, Height / 2, 0) +
        Vector3(0, 0, Sign(Step.Z) * Radius)) then
        NewPos := From;
    end;
  end;
  { follow the floor (steps up to 18, falls) }
  FloorStart := NewPos + Vector3(0, 24, 0);
  if MapRayDown(FloorStart, 24 + 400, FloorDist) then
    NewPos.Y := FloorStart.Y - FloorDist;
  { never from inside the map's areas to outside them: a gap in a floor's
    collision dropped monsters onto a surface 385 below the map, where they
    walked on under it (delta2b: seven imps, out of the player's reach;
    Doom 3's monsters stay in the areas, its AAS and collision see to it) }
  if (NewPos.Y < From.Y - 32) and (FMap.AreaAt(NewPos + Vector3(0, 32, 0)) < 0) and
     (FMap.AreaAt(From + Vector3(0, 32, 0)) >= 0) then
    NewPos := From;
  Result := NewPos;
end;

function TD3Game.AvoidObstacles(const Mover: TD3Monster; const Feet, Dir: TVector3;
  const Distance, Step, SecondsPassed: Single): TVector3;
type
  TObstacle = record
    Name: String;
    Center: TVector3;
    Radius: Single;
    { a moveable (kicked when pressed into), nil for monsters and characters }
    Moveable: TD3Moveable;
  end;
var
  Obstacles: array of TObstacle;
  Count: Integer;
  R, H, Look, Along, Across, Best, Reach, D, Alpha, Side, Into, Moved: Single;
  I, Nearest: Integer;
  ToC, Steer, Next, N: TVector3;

  procedure Add(const AName: String; const C: TVector3; const Rad, Bottom, Top: Single;
    const AMoveable: TD3Moveable = nil);
  begin
    { only what stands within its height and near enough to matter }
    if (Top < Feet.Z + 4) or (Bottom > Feet.Z + H) then
      Exit;
    if Sqr(C.X - Feet.X) + Sqr(C.Y - Feet.Y) > Sqr(Look + R + Rad) then
      Exit;
    if Count = Length(Obstacles) then
      SetLength(Obstacles, Count * 2 + 8);
    Obstacles[Count].Name := AName;
    Obstacles[Count].Center := Vector3(C.X, C.Y, 0);
    Obstacles[Count].Radius := Rad;
    Obstacles[Count].Moveable := AMoveable;
    Inc(Count);
  end;

  { Dir turned by Angle (radians, counterclockwise seen from above) }
  function Turn(const V: TVector3; const Angle: Single): TVector3;
  begin
    Result := Vector3(V.X * Cos(Angle) - V.Y * Sin(Angle), V.X * Sin(Angle) + V.Y * Cos(Angle), 0);
  end;

  { clear of the world over a short way that way (monster clip too) }
  function WayClear(const V: TVector3): Boolean;
  var
    From: TVector3;
  begin
    From := D3ToCge(Feet + Vector3(0, 0, H / 2));
    Result := not MonsterSegmentCollision(From, From + D3ToCge(V * (R + 24)));
  end;

var
  Mon: TD3Monster;
  A: TD3Actor;
  M: TD3Moveable;
  P, HS, Pos: TVector3;
begin
  Result := Dir * Step;
  Mover.BlockedBy := nil;
  if AvoidObstaclesOn < 0 then
    AvoidObstaclesOn := Ord(GetEnvironmentVariable('CD3_AVOID_OBSTACLES') <> '0');
  if (AvoidObstaclesOn = 0) or (Step <= 0) then
    Exit;
  { idAI::CheckObstacleAvoidance: ignore_obstacles goes straight }
  if not Mover.IgnoreObstaclesRead then
  begin
    Mover.IgnoreObstaclesRead := True;
    Mover.IgnoreObstacles := Mover.Model.Entity.BoolValue('ignore_obstacles',
      (Mover.Model.EntityDef <> nil) and (StrToIntDef(Mover.Model.EntityDef.Values['ignore_obstacles'], 0) <> 0));
  end;
  if Mover.IgnoreObstacles then
    Exit;
  { two monsters in a narrow way each blocked by the other: after a second
    they walk through (as before obstacles counted), for a while }
  if FTime < Mover.AvoidOffUntil then
    Exit;
  R := Mover.Radius;
  H := Mover.Height;
  { idAI looks a little ahead: about its size, never past its goal }
  Look := Min(Max(R * 3, 48), Distance);
  Count := 0;
  { solid things: living monsters (corpses are CONTENTS_CORPSE, not in the
    monsters' clip), characters, moveables }
  for Mon in FMonsters do
    if (Mon <> Mover) and (Mon.State <> msDead) and Mon.Model.Holder.Exists and
       not Mon.Model.Hidden then
    begin
      P := CgeToD3(Mon.Position);
      Add(Mon.Model.Entity.Name, P, Mon.Radius, P.Z, P.Z + Mon.Height);
    end;
  for A in FActors do
    if (A.Monster = nil) and A.Model.Holder.Exists and not A.Model.Hidden then
    begin
      P := CgeToD3(A.Model.Holder.Translation);
      Add(A.Model.Entity.Name, P, ActorRadius(A), P.Z, P.Z + ActorHeight(A));
    end;
  { the player, unless it is after him (GetObstacles ignores the enemy) }
  if PlayerByPhysics and not PlayerDead and (Mover.Actor <> nil) and not Mover.Actor.HasEnemy then
  begin
    P := CgeToD3(PlayerFeet);
    Add('the player', P, PlayerRadius, P.Z, P.Z + PlayerBodyHeight);
  end;
  for M in FMoveables do
    if not M.Brush.Hidden and (M.Brush.Scene <> nil) and M.Brush.Scene.Exists then
    begin
      P := M.Center;
      HS := M.WorldHalfSize;
      { the box's footprint as a circle a little inside its corners }
      Add(M.Brush.Entity.Name, P, Max(HS.X, HS.Y), P.Z - HS.Z, P.Z + HS.Z, M);
    end;
  { jammed: a second of steps got it less than a quarter of their length
    away (the obstacles' or the walls' doing). Not how much nearer its goal:
    a route leads away from it too }
  if (Mover.AvoidWindowStart <= 0) or (FTime < Mover.AvoidWindowStart) or
     (FTime - Mover.AvoidWindowStart > 3) then
  begin
    { a new second (also after a pause in its walking) }
    Mover.AvoidWindowStart := FTime;
    Mover.AvoidWindowPos := Vector3(Feet.X, Feet.Y, 0);
    Mover.AvoidWindowSteps := 0;
  end else
  if FTime - Mover.AvoidWindowStart >= 1 then
  begin
    Moved := PointsDistance(Vector3(Feet.X, Feet.Y, 0), Mover.AvoidWindowPos);
    if Moved < Mover.AvoidWindowSteps * 0.25 then
    begin
      Mover.AvoidOffUntil := FTime + 1.5;
      Mover.AvoidWindowStart := 0;
      WritelnLog('Doom3World', '%s jammed by obstacles at %.0f %.0f %.0f: walks through them for 1.5 s',
        [Mover.Model.Entity.Name, Feet.X, Feet.Y, Feet.Z]);
      Exit;
    end;
    Mover.AvoidWindowStart := FTime;
    Mover.AvoidWindowPos := Vector3(Feet.X, Feet.Y, 0);
    Mover.AvoidWindowSteps := 0;
  end;
  Mover.AvoidWindowSteps := Mover.AvoidWindowSteps + Step;
  if Count = 0 then
    Exit;
  { the nearest one across its way ahead }
  Nearest := -1;
  Best := MaxSingle;
  for I := 0 to Count - 1 do
  begin
    ToC := Obstacles[I].Center - Vector3(Feet.X, Feet.Y, 0);
    Along := TVector3.DotProduct(ToC, Dir);
    Across := Abs(ToC.X * Dir.Y - ToC.Y * Dir.X);
    Reach := R + Obstacles[I].Radius;
    if (Along > 0) and (Along < Look + Obstacles[I].Radius) and (Across < Reach) and
       (Along < Best) then
    begin
      Best := Along;
      Nearest := I;
    end;
  end;
  Steer := Dir;
  if Nearest >= 0 then
  begin
    ToC := Obstacles[Nearest].Center - Vector3(Feet.X, Feet.Y, 0);
    D := ToC.Length;
    Reach := R + Obstacles[Nearest].Radius + 2;
    { past it on the side it leaves more room on: towards the tangent of
      the circle it must keep out of (the side of the wall-free way first) }
    if D > Reach then
      Alpha := ArcSin(Reach / D)
    else
      Alpha := Pi / 2;
    Side := Sign(Dir.X * ToC.Y - Dir.Y * ToC.X);
    if Side = 0 then
      Side := 1;
    { the obstacle is left of the way (Side > 0): pass it on the right }
    Next := Turn(ToC.Normalize, -Side * Alpha);
    if not WayClear(Next) then
    begin
      N := Turn(ToC.Normalize, Side * Alpha);
      if WayClear(N) then
        Next := N;
    end;
    { never more than a right angle off its way (it would turn back) }
    if TVector3.DotProduct(Next, Dir) > -0.1 then
      Steer := Next;
    if System.Pos('|' + Obstacles[Nearest].Name + '|', Mover.AvoidLogged) = 0 then
    begin
      if Mover.AvoidLogged = '' then
        Mover.AvoidLogged := '|';
      Mover.AvoidLogged := Mover.AvoidLogged + Obstacles[Nearest].Name + '|';
      WritelnLog('Doom3World', '%s steers around %s', [Mover.Model.Entity.Name, Obstacles[Nearest].Name]);
    end;
  end;
  Result := Steer * Step;
  { and never into one: the part of the step towards one it touches goes }
  Pos := Vector3(Feet.X, Feet.Y, 0);
  for I := 0 to Count - 1 do
  begin
    Reach := R + Obstacles[I].Radius;
    N := Pos + Result - Obstacles[I].Center;
    if N.Length >= Reach then
      Continue;
    N := Pos - Obstacles[I].Center;
    if N.Length < 0.01 then
      Continue;
    N := N.Normalize;
    Into := TVector3.DotProduct(Result, N);
    if Into < 0 then
    begin
      Result := Result - N * Into;
      { pressed into a moveable: idAI::AnimMove kicks it (kick_force 60,
        each of Doom 3's 60 frames a second) }
      if (Obstacles[I].Moveable <> nil) and (Into < -0.25 * Step) then
      begin
        Mover.BlockedBy := Obstacles[I].Moveable;
        KickMoveable(Obstacles[I].Moveable, Feet, 60 * Max(1, Ceil(SecondsPassed * 60 - 0.001)));
        if System.Pos('|kick:' + Obstacles[I].Name + '|', Mover.AvoidLogged) = 0 then
        begin
          if Mover.AvoidLogged = '' then
            Mover.AvoidLogged := '|';
          Mover.AvoidLogged := Mover.AvoidLogged + 'kick:' + Obstacles[I].Name + '|';
          WritelnLog('Doom3World', '%s kicks %s out of its way', [Mover.Model.Entity.Name, Obstacles[I].Name]);
        end;
      end;
    end;
  end;
end;

procedure TD3Game.KickMoveable(const M: TD3Moveable; const From: TVector3; const Force: Single);
var
  Delta, Perpendicular: TVector3;
begin
  if (M = nil) or M.Brush.Hidden or (M.Brush.Scene = nil) then
    Exit;
  Delta := M.Origin - From;
  if Delta.Length < 0.01 then
    Exit;
  Delta := Delta.Normalize;
  Perpendicular := Vector3(-Delta.Y, Delta.X, 0);
  Delta.Z := Delta.Z + 0.5;
  Delta := Delta + Perpendicular * ((Random * 2 - 1) * 0.5);
  M.Velocity := M.Velocity + Delta * Force;
  M.AtRest := False;
  M.Settling := False;
end;

function TD3Game.SetEntityOrigin(const AName: String; const P: TVector3): Boolean;
var
  M: TD3Moveable;
  Mon: TD3Monster;
  A: TD3Actor;
begin
  Result := True;
  for M in FMoveables do
    if SameText(M.Brush.Entity.Name, AName) and (M.Brush.Scene <> nil) then
    begin
      WakeMoveablesOn(M);
      M.Brush.Scene.Translation := D3ToCge(P);
      M.Velocity := TVector3.Zero;
      M.AngVel := TVector3.Zero;
      M.AtRest := False;
      M.Settling := False;
      Exit;
    end;
  for Mon in FMonsters do
    if SameText(Mon.Model.Entity.Name, AName) then
    begin
      Mon.Model.Holder.Translation := D3ToCge(P);
      Exit;
    end;
  for A in FActors do
    if SameText(A.Model.Entity.Name, AName) then
    begin
      A.Model.Holder.Translation := D3ToCge(P);
      Exit;
    end;
  Result := False;
end;

function TD3Game.FlyStep(const From, Step: TVector3; const Radius, Height: Single;
  out Blocked: Boolean): TVector3;
var
  Axis: Integer;
  S, Center, Reach: TVector3;
begin
  { CGE coordinates: From is the feet; each axis slides on its own }
  Blocked := False;
  Result := From;
  for Axis := 0 to 2 do
  begin
    if Step.Data[Axis] = 0 then
      Continue;
    S := TVector3.Zero;
    S.Data[Axis] := Step.Data[Axis];
    Center := Result + Vector3(0, Height / 2, 0);
    { the side it moves to: its radius, or half its height up and down }
    Reach := TVector3.Zero;
    if Axis = 1 then
      Reach.Data[Axis] := Sign(S.Data[Axis]) * Height / 2
    else
      Reach.Data[Axis] := Sign(S.Data[Axis]) * Radius;
    if MonsterSegmentCollision(Center, Center + S + Reach) then
      Blocked := True
    else
      Result := Result + S;
  end;
end;

procedure TD3Game.UpdateFlying(const A: TD3Actor; const SecondsPassed: Single);
const
  { idAI: AI_SEEK_PREDICTION, AI_FLY_DAMPENING }
  SeekPrediction = 0.3;
  FlyDampening = 0.15;
var
  Pos, Feet, Goal, Vel, Dir, Target, Left, Up, Center: TVector3;
  Radius, Height, Speed, S, T, Roll, Pitch, HitDist: Single;
  Reached, Blocked: Boolean;
  Axis: TMatrix3;

  { idAI's Seek: towards Goal, from where it will be soon }
  function Seek(const Goal: TVector3): TVector3;
  begin
    Result := (Goal - (Pos + Vel * SeekPrediction)) * SecondsPassed;
  end;

  procedure Stop;
  begin
    A.Moving := False;
    A.ChaseEnemy := False;
    A.MoveDirect := False;
  end;

begin
  Pos := CgeToD3(A.Model.Holder.Translation);
  Feet := CgeToD3(PlayerFeet);
  Radius := ActorRadius(A);
  Height := ActorHeight(A);
  { idAI::ReachedPos }
  if A.Moving then
  begin
    if A.ChaseEnemy then
      Reached := not A.HasEnemy or
        (Sqrt(Sqr(Feet.X - Pos.X) + Sqr(Feet.Y - Pos.Y)) <= A.MeleeRange)
    else
      Reached := (Sqrt(Sqr(A.Goal.X - Pos.X) + Sqr(A.Goal.Y - Pos.Y)) <= 16) and
        (A.Goal.Z >= Pos.Z - 16) and (A.Goal.Z <= Pos.Z + Height);
    if Reached then
      Stop;
  end;
  if A.Moving then
    Speed := A.FlySpeed
  else
    Speed := 0;
  Vel := A.Velocity;
  Axis := AnglesMatrix(Vector3(0, A.Yaw, 0));
  Left := Vector3(Axis.Data[1, 0], Axis.Data[1, 1], Axis.Data[1, 2]);
  Up := Vector3(0, 0, 1);
  if not A.MoveDirect then
  begin
    if A.Moving and A.ChaseEnemy then
      Goal := Feet
    else
    if A.Moving then
      Goal := A.Goal
    else
      Goal := Pos;
    { around walls: along its AAS route }
    if A.Moving then
    begin
      Goal := FlyRouteWaypoint(A.Route, Pos, Goal, Radius, Height, A.Model);
      if A.ChaseEnemy and A.Route.ClosedOff then
        Goal := Pos;
    end;
    if Speed > 0 then
      Vel := Vel + Seek(Goal) * A.FlySeekScale;
    { idAI::AddFlyBob }
    if A.FlyBobStrength <> 0 then
    begin
      T := FTime + A.Handle * 0.497;
      Vel := Vel + (Left * Sin(T * A.FlyBobHorz) + Up * Sin(T * A.FlyBobVert)) *
        (A.FlyBobStrength * SecondsPassed);
    end;
    { idAI::AdjustFlyHeight: up to the enemy's eyes plus fly_offset (not
      when flying to a position), as far as the ceiling lets it }
    if A.HasEnemy and not (A.Moving and not A.ChaseEnemy) then
    begin
      Target := Vector3(Pos.X, Pos.Y, Feet.Z + PlayerEyeHeight + A.FlyOffset);
      Center := D3ToCge(Pos) + Vector3(0, Height / 2, 0);
      S := Target.Z - Pos.Z;
      if (Abs(S) > 0.01) and
         (FMap.World.WorldRayCast(Center, Vector3(0, Sign(S), 0), HitDist) <> nil) and
         (HitDist < Abs(S) + Height / 2) then
        Target.Z := Pos.Z + Sign(S) * Max(0, HitDist - Height / 2);
      Vel := Vel + Seek(Target);
    end;
    { idAI::AdjustFlySpeed: damp, then ease towards the move's speed }
    Vel := Vel - Vel * (FlyDampening * SecondsPassed);
    S := Vel.Length;
    if S > 0.0001 then
      Dir := Vel / S
    else
      Dir := TVector3.Zero;
    S := S + (Speed - S) * SecondsPassed;
    if S < 0 then
      S := 0
    else
    if (Speed > 0) and (S > Speed) then
      S := Speed;
    Vel := Dir * S;
  end;
  { idAI::FlyTurn: moving, it faces where it flies }
  if A.Moving and not A.MoveDirect and (Sqr(Vel.X) + Sqr(Vel.Y) > 0.1) then
    A.IdealYaw := RadToDeg(ArcTan2(Vel.Y, Vel.X));
  if not MonsterStep(A.Model, A.Monster, Pos, Vel * SecondsPassed, True, Goal, Blocked) then
    Goal := CgeToD3(FlyStep(A.Model.Holder.Translation, D3ToCge(Vel * SecondsPassed), Radius, Height, Blocked));
  A.Model.Holder.Translation := D3ToCge(KeepOffPlayer(A.Model, A.Monster, Pos,
    Goal,
    False, Pos));
  if Blocked and A.MoveDirect then
  begin
    { a charge stops at the wall }
    Stop;
    Vel := TVector3.Zero;
  end;
  A.Velocity := Vel;
  { idAI::AdjustFlyingAngles: lean into turns }
  if Vel.Length < 5 then
  begin
    Roll := 0;
    Pitch := 0;
  end else
  begin
    Roll := EnsureRange(TVector3.DotProduct(Vel, Left) * -A.FlyRollScale / Max(1, A.FlySpeed),
      -A.FlyRollMax, A.FlyRollMax);
    Pitch := EnsureRange(TVector3.DotProduct(Vel, Up) * -A.FlyPitchScale / Max(1, A.FlySpeed),
      -A.FlyPitchMax, A.FlyPitchMax);
  end;
  { idAI eases them by 5% a tick (60 a second) }
  T := 1 - Power(0.95, SecondsPassed * 60);
  A.FlyRoll := A.FlyRoll + (Roll - A.FlyRoll) * T;
  A.FlyPitch := A.FlyPitch + (Pitch - A.FlyPitch) * T;
end;

function TD3Game.ActorRadius(const A: TD3Actor): Single;
begin
  if A.Monster <> nil then
    Result := A.Monster.Radius
  else
    Result := ParseVector3(A.Model.Entity.Value('size'), Vector3(32, 32, 72)).X / 2;
end;

function TD3Game.ActorHeight(const A: TD3Actor): Single;
begin
  if A.Monster <> nil then
    Result := A.Monster.Height
  else
    Result := ParseVector3(A.Model.Entity.Value('size'), Vector3(32, 32, 72)).Z;
end;

procedure TD3Game.KillActor(const A: TD3Actor);
begin
  if (A.Monster = nil) or (A.Monster.State = msDead) then
    Exit;
  A.Monster.Health := 0;
  A.Monster.State := msDead;
  A.Monster.StateTime := 0;
  WritelnLog('Doom3World', 'Killed %s (%s, script)', [A.Model.Entity.Name, A.Model.Entity.ClassName_]);
  MonsterSound(A.Monster, 'snd_death');
  if not MonsterDeathModel(A.Monster) then
    MonsterRagdoll(A.Monster, TVector3.Zero);
  MonsterKilledTargets(A.Monster);
  ActorDamaged(A, True, True);
end;

procedure TD3Game.SetMonsterYaw(const M: TD3Monster; const YawDeg: Single);
begin
  M.Yaw := YawDeg;
  SetD3Rotation(M.Model.Holder, YawMatrix(YawDeg));
end;

procedure TD3Game.Spawn;
var
  OwnDefs: String;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  E: TD3MapEntity;
  Hidden, Dormant: Integer;
  Mon: TD3Monster;
  Cls: String;
begin
  Clear;
  D3ScriptRandomReset;
  FDeadTime := 0;
  { idPlayer::Spawn: the level's "no_Weapons" (Mars City 1 before the
    player gets them) }
  if FMap.MapFile <> nil then
    for E in FMap.MapFile.Entities do
      if SameText(E.ClassName_, 'worldspawn') then
      begin
        FWeaponsDisabled := E.BoolValue('no_Weapons');
        Break;
      end;
  if FMap.MapName <> '' then
  begin
    FAasIncoming := nil;
    FPvsValid := False;
    FConnected := nil;
    FWorldBox := TBox3D.Empty;
    FDormantCount := 0;
    FAas := TD3AasFile.Create;
    if not FAas.LoadFromVfs(TDoom3Map.MapBasePath(FMap.MapName) + '.aas48') then
      FreeAndNil(FAas);
    FreeAndNil(FAasFiles);
  end;
  SpawnBindAnchors;
  for B in FMap.Brushes do
  begin
    SpawnMover(B);
  JoinDoorTeams;
    if B.Entity.Value('spawnclass') = 'idMoveable' then
      SpawnMoveable(B);
  end;
  for ME in FMap.Models do
  begin
    if ME.Entity.Value('spawnclass') = 'idAnimated' then
    begin
      SpawnAnimated(ME);
      Continue;
    end;
    if D3CinematicAI(ME.Entity) then
    begin
      SpawnCinematicAI(ME);
      Continue;
    end;
    if (not D3IsMonster(ME.Entity)) or ME.Hidden then
      Continue;
    SpawnMonster(ME);
  end;
  if FMap.MapFile <> nil then
    for E in FMap.MapFile.Entities do
    begin
      if E.Name <> '' then
        FEntities.AddOrSetValue(LowerCase(E.Name), E);
      Cls := LowerCase(E.ClassName_);
      if (Cls = 'light') and E.HasKey('s_shader') then
        SpawnLightSound(E);
      { idPortalSky::Spawn: active from the start unless "triggered" }
      if (Cls = 'info_portalsky') and not E.BoolValue('triggered') then
        FPortalSky := E;
      if Cls = 'speaker' then
        SpawnSpeaker(E)
      else
      if (Cls = 'trigger_once') or (Cls = 'trigger_multiple') or (Cls = 'trigger_hurt') or
         (Cls = 'trigger_flashlight') or (Cls = 'trigger_entityname') or (Cls = 'trigger_touch') or
         (Cls = 'trigger_facing') then
        SpawnTrigger(E)
      else
      if E.Value('spawnclass') = 'idCombatNode' then
        SpawnCombatNode(E)
      else
      if (E.Value('spawnclass') = 'idItem') or (E.Value('spawnclass') = 'idMoveableItem') or
         (E.Value('spawnclass') = 'idItemPowerup') or (E.Value('spawnclass') = 'idPDAItem') or
         (E.Value('spawnclass') = 'idMoveablePDAItem') or (E.Value('spawnclass') = 'idVideoCDItem') then
        SpawnItem(E)
      else
        SpawnMisc(E);
    end;
  LinkLightSounds;
  FMap.UpdateLightModels;
  SpawnEmitters;
  SpawnParticleDeforms;
  SpawnFuncPortals;
  SpawnVacuum;
  PoseEnvRagdolls;
  SpawnHangingFigures;
  InitInventory;
  { Doom 3 gives the player the "personal" PDA }
  if PdaDecl('personal') <> nil then
    GivePDA('personal', True);
  SpawnPlayerModel;
  SpreadLocations;
  SpawnBindings;
  LoadProfileStep('spawn');
  StartScripts;
  LoadProfileStep('scripts');
  SpawnActors;
  LoadProfileStep('actors');
  Hidden := 0;
  Dormant := 0;
  for ME in FMap.Models do
    if ME.Hidden and D3IsMonster(ME.Entity) then
      Inc(Hidden);
  for Mon in FMonsters do
    if Mon.Dormant then
      Inc(Dormant);
  { the maps' own monster defs (D3IsMonster by their script object) }
  OwnDefs := '';
  for ME in FMap.Models do
    if D3IsMonster(ME.Entity) and (Copy(LowerCase(ME.Entity.ClassName_), 1, 8) <> 'monster_') then
      OwnDefs := OwnDefs + ' ' + ME.Entity.Name + ' (' + ME.Entity.ClassName_ + ', ' + ME.Entity.Value('scriptobject') + ')';
  if OwnDefs <> '' then
    WritelnLog('Doom3World', 'Monsters by their script object (classes not named monster_*):%s', [OwnDefs]);
  WritelnLog('Doom3World', 'Spawned %d movers, %d monsters (%d dormant until triggered, %d hidden), %d speakers, %d triggers, %d bound entities',
    [FMovers.Count, FMonsters.Count, Dormant, Hidden, FSpeakers.Count, FTriggers.Count, FBindings.Count]);
end;

procedure TD3Game.RunScriptFunction(const AName: String);
begin
  CallScript(AName, 'the console');
end;

function MonsterBoxOn: Boolean; forward;

function TD3Game.SpawnMonster(const ME: TD3ModelEntity): TD3Monster;
var
  Lo, Hi: TVector3;
begin
  Result := TD3Monster.Create;
  Result.Model := ME;
  Result.Health := 50;
  if ME.EntityDef <> nil then
    Result.Health := StrToIntDef(ME.EntityDef.Values['health'], 50);
  Result.Health := ME.Entity.IntValue('health', Result.Health);
  Result.Radius := 20;
  Result.Height := 72;
  { "use_combat_bbox" with "maxs": that wide (the guardian's spawner) }
  if ME.Entity.BoolValue('use_combat_bbox') and (ME.Entity.Value('maxs') <> '') then
    Result.Radius := Max(8, ME.Entity.VectorValue('maxs', Vector3(20, 20, 36)).X);
  Result.HitRadius := Result.Radius;
  Result.HitHeight := Result.Height;
  { else its "size" (boxes around the origin, turrets', stay so) }
  if MonsterBoxOn and not ME.Entity.BoolValue('use_combat_bbox') and BodyBox(ME, Result, Lo, Hi, True) and
     (Lo.Z = 0) then
  begin
    Result.Radius := Hi.X;
    Result.Height := Hi.Z;
    Result.HitRadius := Min(Result.HitRadius, Result.Radius);
    Result.HitHeight := Min(Result.HitHeight, Result.Height);
  end;
  Result.Yaw := ME.Entity.Angle;
  Result.Dormant := ME.Entity.BoolValue('trigger');
  { hidden until triggered: posed at its anim's "frame", not played (its
    frame commands would fire now: phobos2's hunter intro starts the
    plasma jets and fires trigger_once_36 on its first frame) }
  if (ME.Entity.Value('anim') <> '') and ME.Entity.BoolValue('hide') then
    ME.Instance.SetFrame(ME.Entity.Value('anim'), Max(1, ME.Entity.IntValue('frame', 1)))
  else
  if ME.Entity.Value('anim') <> '' then
    ME.Instance.PlayAnim(ME.Entity.Value('anim'));
  FMonsters.Add(Result);
end;

procedure TD3Game.SpawnTrigger(const E: TD3MapEntity);
var
  T: TD3Trigger;
  Model: TD3CollisionModel;
  Rot: TMatrix3;
  V, W, BoxMin, BoxMax, BMin, BMax: TVector3;
  I, J, K: Integer;
  DamageDef, Def: TStringList;
begin
  { idGameLocal::InhibitEntitySpawn: not there at this skill (le_enpro2's
    trigger_once_23 is "not_easy" and "not_medium"; env
    CD3_TRIGGER_SKILL=0 spawns them all) }
  if TDoom3Map.EntityInhibited(E) and (GetEnvironmentVariable('CD3_TRIGGER_SKILL') <> '0') then
    Exit;
  { the volume: the entity's collision model (brush triggers), placed at
    its origin and rotated }
  if FMap.Collision = nil then
    Exit;
  Model := FMap.Collision.FindModel(E.Value('model', E.Name));
  if (Model = nil) or (Length(Model.Vertices) = 0) then
    Exit;
  Rot := E.Rotation;
  BoxMin := Vector3(MaxSingle, MaxSingle, MaxSingle);
  BoxMax := -BoxMin;
  for I := 0 to High(Model.Vertices) do
  begin
    V := Model.Vertices[I];
    { rows of Rot are the rotated axes }
    W := E.Origin + Vector3(
      V.X * Rot.Data[0, 0] + V.Y * Rot.Data[1, 0] + V.Z * Rot.Data[2, 0],
      V.X * Rot.Data[0, 1] + V.Y * Rot.Data[1, 1] + V.Z * Rot.Data[2, 1],
      V.X * Rot.Data[0, 2] + V.Y * Rot.Data[1, 2] + V.Z * Rot.Data[2, 2]);
    W := D3ToCge(W);
    for J := 0 to 2 do
    begin
      BoxMin.Data[J] := Min(BoxMin.Data[J], W.Data[J]);
      BoxMax.Data[J] := Max(BoxMax.Data[J], W.Data[J]);
    end;
  end;

  T := TD3Trigger.Create;
  T.Entity := E;
  T.Box := Box3D(BoxMin, BoxMax);
  { several brushes: each one's box (rotated, its corners' bounds) }
  if Length(Model.Brushes) > 1 then
  begin
    SetLength(T.Parts, Length(Model.Brushes));
    for I := 0 to High(Model.Brushes) do
    begin
      BMin := Vector3(MaxSingle, MaxSingle, MaxSingle);
      BMax := -BMin;
      for K := 0 to 7 do
      begin
        V := Vector3(
          Iff(K and 1 = 0, Model.Brushes[I].Mins.X, Model.Brushes[I].Maxs.X),
          Iff(K and 2 = 0, Model.Brushes[I].Mins.Y, Model.Brushes[I].Maxs.Y),
          Iff(K and 4 = 0, Model.Brushes[I].Mins.Z, Model.Brushes[I].Maxs.Z));
        W := D3ToCge(E.Origin + Vector3(
          V.X * Rot.Data[0, 0] + V.Y * Rot.Data[1, 0] + V.Z * Rot.Data[2, 0],
          V.X * Rot.Data[0, 1] + V.Y * Rot.Data[1, 1] + V.Z * Rot.Data[2, 1],
          V.X * Rot.Data[0, 2] + V.Y * Rot.Data[1, 2] + V.Z * Rot.Data[2, 2]));
        for J := 0 to 2 do
        begin
          BMin.Data[J] := Min(BMin.Data[J], W.Data[J]);
          BMax.Data[J] := Max(BMax.Data[J], W.Data[J]);
        end;
      end;
      T.Parts[I] := Box3D(BMin, BMax);
    end;
  end;
  if SameText(E.ClassName_, 'trigger_once') then
    T.Kind := tkOnce
  else
  if SameText(E.ClassName_, 'trigger_hurt') then
    T.Kind := tkHurt
  else
  if SameText(E.ClassName_, 'trigger_touch') then
  begin
    { idTrigger_Touch::Spawn: off unless "start_on" }
    T.Kind := tkTouch;
    T.Disabled := not E.BoolValue('start_on', False);
  end else
    T.Kind := tkMultiple;
  Def := Decls.EntityDef(E.ClassName_);
  T.Facing := E.BoolValue('facing', (Def <> nil) and (StrToIntDef(Def.Values['facing'], 0) <> 0)) or
    SameText(E.ClassName_, 'trigger_facing');
  if T.Facing then
  begin
    T.FacingDir := Vector3(Cos(DegToRad(E.Angle)), Sin(DegToRad(E.Angle)), 0);
    T.AngleLimit := E.FloatValue('angleLimit', 30);
  end;
  if T.Kind = tkHurt then
  begin
    { idTrigger_Hurt: damage every "delay" seconds while touched }
    T.Wait := E.FloatValue('delay', 1);
    T.Disabled := not E.BoolValue('on', True);
    T.Damage := 10;
    T.DamageDefName := E.Value('def_damage', 'damage_painTrigger');
    DamageDef := Decls.EntityDef(T.DamageDefName);
    if DamageDef <> nil then
      T.Damage := StrToIntDef(DamageDef.Values['damage'], T.Damage);
  end else
  begin
    T.Delay := E.FloatValue('delay', 0);
    T.Wait := E.FloatValue('wait', 0.5);
  end;
  T.WaitingForActivation := E.BoolValue('triggerFirst');
  T.NoTouch := E.BoolValue('noTouch');
  if SameText(E.ClassName_, 'trigger_entityname') then
    T.EntityName := LowerCase(E.Value('entityname', 'player1'));
  { idTrigger_Multi::Spawn }
  T.TouchClient := E.BoolValue('anyTouch') or not E.BoolValue('noClient');
  T.TouchOther := E.BoolValue('anyTouch') or E.BoolValue('noClient');
  T.Flashlight := E.BoolValue('flashlight_trigger', SameText(E.ClassName_, 'trigger_flashlight'));
  FTriggers.Add(T);
end;

function TD3Game.EntityRemoved(const AName: String): Boolean;
begin
  Result := FRemovedNames.IndexOf(LowerCase(AName)) >= 0;
end;

function TD3Game.FindEntity(const AName: String): TD3MapEntity;
begin
  if not FEntities.TryGetValue(LowerCase(AName), Result) then
    Result := nil;
end;

function FxDuration(const Decl: TD3FxDecl): Single;
var
  A: TD3FxAction;
begin
  { idEntityFx::Duration: the latest delay + duration of its actions }
  Result := 0;
  for A in Decl.Actions do
    Result := Max(Result, A.Delay + A.Duration);
end;

procedure TD3Game.StartSpawnSpot(const DevMap: Boolean);
var
  I: Integer;
  E: TD3MapEntity;
begin
  if (FMap = nil) or (FMap.MapFile = nil) then
    Exit;
  if DevMap then
  begin
    E := FindEntity('devmap');
    if E <> nil then
    begin
      WritelnLog('Doom3World', 'Play testing items: "devmap" fires its targets (the map was started directly)');
      ActivateTargetsNow(E);
    end;
  end;
  { idGameLocal::SelectInitialSpawnPoint: the first info_player_start, as
    TDoom3Map.SpawnOrigin }
  for I := 1 to FMap.MapFile.Entities.Count - 1 do
  begin
    E := FMap.MapFile.Entities[I];
    if SameText(E.ClassName_, 'info_player_start') then
    begin
      ActivateTargets(E, 0);
      Break;
    end;
  end;
end;

procedure TD3Game.Unsupported(const What: String);
begin
  if FUnsupported.IndexOf(What) < 0 then
  begin
    FUnsupported.Add(What);
    WritelnLog('Doom3World', 'Not supported yet: %s', [What]);
  end;
end;

procedure TD3Game.ActivateTargets(const E: TD3MapEntity; const Delay: Single);
var
  P: TD3PendingTargets;
begin
  { a late event's delay counts from its own moment }
  P.Time := FTime - FEventLate + Max(0, Delay);
  P.Entity := E;
  FPending.Add(P);
end;

procedure TD3Game.ActivateTargetsNow(const E: TD3MapEntity);
var
  I: Integer;
  Key: String;
  Target: TD3MapEntity;
begin
  { idTrigger::CallScript: the "call" function, in a new script thread }
  if E.HasKey('call') then
    CallScript(E.Value('call'), E.Name);
  for I := 0 to E.Pairs.Count - 1 do
  begin
    Key := LowerCase(E.Pairs.Names[I]);
    { "target", "target1", "target2"... (not "targetname" etc.) }
    if (Copy(Key, 1, 6) <> 'target') or
       ((Length(Key) > 6) and not CharInSet(Key[7], ['0'..'9'])) then
      Continue;
    Target := FindEntity(E.Pairs.ValueFromIndex[I]);
    if Target <> nil then
      Activate(Target);
  end;
end;

procedure TD3Game.FireTrigger(const T: TD3Trigger);
begin
  if T.Disabled then
    Exit;
  { idTrigger_Multi::TriggerAction: "wait" below 0 (trigger_once's) fires
    once, then the trigger removes itself }
  if (T.Kind = tkOnce) or (T.Wait < 0) then
    T.Disabled := True;
  T.NextTime := FTime + T.Wait;
  WritelnLog('Doom3World', 'Trigger %s fired', [T.Entity.Name]);
  ActivateTargets(T.Entity, T.Delay);
end;

procedure TD3Game.RemoveEntity(const E: TD3MapEntity);
var
  I: Integer;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  Mon: TD3Monster;
  Act: TD3Actor;
  S: TD3Speaker;
  SL: TD3ScriptLight;
  Trig: TD3Trigger;
  Em: TD3EmitterEntity;
  Bnd: TD3Binding;
  Master: TCastleTransform;
  Bound: TStringList;
  Other: TD3MapEntity;
begin
  if (FScriptSpawned.IndexOf(E) >= 0) and (FRemovedSpawned.IndexOf(LowerCase(E.Name)) < 0) then
    FRemovedSpawned.Add(LowerCase(E.Name));
  FRemovedNames.Add(LowerCase(E.Name));
  { a trigger volume bound to it stays where it is }
  if TransformOf(E.Name) <> nil then
    for Trig in FTriggers do
      if Trig.Master = TransformOf(E.Name) then
      begin
        Trig.Master := nil;
        Trig.JointModel := nil;
      end;
  SL := ScriptLightOf(E.Name);
  if SL <> nil then
  begin
    SL.On := False;
    ApplyScriptLight(SL);
  end;
  I := FMap.FindLight(E.Name);
  if I >= 0 then
  begin
    { a fog light that is off is still there, black }
    if FMap.Light(I).Fog >= 0 then
      FMap.SetLightParm(I, 3, -1);
    FMap.SetLightOn(I, False);
  end;
  B := FMap.FindBrush(E.Name);
  if B <> nil then
  begin
    B.SetHidden(True);
    { a mover a script spawned and removed (comm1 makes a pipe every few
      seconds): its nodes are freed, the empty scene stays for what still
      refers to it (bindings, its script mover); not with sprites, which
      the map's particle deforms point at }
    if B.Spawned and not B.Scene.ProcessEvents then
      B.Scene.Load(TX3DRootNode.Create, True);
  end;
  ME := FMap.FindModelEntity(E.Name);
  if ME <> nil then
  begin
    ME.Hidden := True;
    ME.Holder.Exists := False;
    for Mon in FMonsters do
      if Mon.Model = ME then
      begin
        Mon.Removed := True;
        Mon.State := msDead;
        Mon.StateTime := 1000;
      end;
    { its scripts end with it: mars_city2's marscity2_hallway_zombie_2,
      taken away by func_remove_14, chased the player on unseen }
    for Act in FActors do
      if Act.Model = ME then
      begin
        Act.Thinking := False;
        Act.Moving := False;
        Act.ChaseEnemy := False;
      end;
  end;
  for S in FSpeakers do
    if S.Entity = E then
    begin
      S.On := False;
      S.Source.Sound := nil;
    end;
  Em := EmitterEntityOf(E);
  if Em <> nil then
  begin
    Em.On := False;
    Em.Emitter.Enabled := False;
  end;
  { an fx entity: its effect stops, and it doesn't play again }
  if (LowerCase(E.ClassName_) = 'func_fx') or (E.Value('spawnclass') = 'idEntityFx') then
  begin
    FFxGone.Add(LowerCase(E.Name));
    for I := FFx.Count - 1 downto 0 do
      if FFx[I].Entity = E then
        RemoveFx(I);
  end;

  { idEntity::RemoveBinds: what is bound to it goes too (the dropship's
    lights and exhaust in Mars City 1); the bindings of transforms, and the
    map's "bind" keys of the others (lights, emitters, fx) }
  Bound := TStringList.Create;
  try
    Master := TransformOf(E.Name);
    if Master <> nil then
      for Bnd in FBindings do
        if (Bnd.Parent = Master) and (NameOfTransform(Bnd.Child) <> '') then
          Bound.Add(NameOfTransform(Bnd.Child));
    if FMap.MapFile <> nil then
      for I := 1 to FMap.MapFile.Entities.Count - 1 do
      begin
        Other := FMap.MapFile.Entities[I];
        if SameText(Other.Value('bind'), E.Name) and (TransformOf(Other.Name) = nil) then
          Bound.Add(Other.Name);
      end;
    for I := 0 to Bound.Count - 1 do
    begin
      Other := FindEntity(Bound[I]);
      { trigger volumes stay (TD3Trigger.Master is let go above) }
      if (Other <> nil) and (Other <> E) and (FRemovedNames.IndexOf(LowerCase(Other.Name)) < 0) and
         (Copy(LowerCase(Other.ClassName_), 1, 8) <> 'trigger_') then
      begin
        WritelnLog('Doom3World', '%s goes with %s, bound to it', [Other.Name, E.Name]);
        RemoveEntity(Other);
      end;
    end;
  finally
    FreeAndNil(Bound);
  end;
end;

procedure TD3Game.RelayActivated(const E: TD3MapEntity; const DefaultWait: Single);
var
  Key: String;
  Next, Wait: Single;
begin
  Key := LowerCase(E.Name);
  if not FRelayNext.TryGetValue(Key, Next) then
    Next := 0;
  if E.BoolValue('triggerFirst', False) and (Next = 0) then
  begin
    { armed: the next activation fires }
    FRelayNext.AddOrSetValue(Key, -1);
    Exit;
  end;
  if FTime < Next then
    Exit;
  Wait := E.FloatValue('wait', DefaultWait);
  if Wait >= 0 then
    Next := FTime + Max(0, Wait + E.FloatValue('random', 0) * (2 * Random - 1))
  else
    Next := 1E30;
  { a "wait" of 0 must not look like "never fired" to triggerFirst }
  if Next = 0 then
    Next := 1E-6;
  FRelayNext.AddOrSetValue(Key, Next);
  ActivateTargets(E, E.FloatValue('delay', 0));
end;

procedure TD3Game.Activate(const E: TD3MapEntity);
var
  Cls: String;
  FadeTime: Single;
  I, Count: Integer;
  Trig: TD3Trigger;
  Mover: TD3Mover;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  Mon: TD3Monster;
  S: TD3Speaker;
  Handled: Boolean;
  SpawnClass: String;
  Em: TD3EmitterEntity;
  GS: TD3GuiSurface;
  F: TD3Fx;
  View: TD3MapEntity;
begin
  Inc(ActivationCount);
  { not spawned at this skill (the map's hard-only monsters): nothing to do }
  if TDoom3Map.EntityInhibited(E) then
    Exit;
  Cls := LowerCase(E.ClassName_);
  Handled := False;
  { idEntity::ActivateTargets: an activated entity's GUIs get onTrigger }
  if FMap <> nil then
    for GS in FMap.GuiSurfaces do
      if SameText(GS.EntityName, E.Name) then
      begin
        { a GUI out of sight sleeps: its clock first, so the time lines its
          onTrigger starts run from now }
        GS.Gui.Update(Round(FMap.Time * 1000));
        if GS.Gui.Trigger then
          WritelnLog('Doom3World', 'GUI %s (%s) triggered', [GS.Gui.Name, E.Name]);
      end;

  Em := EmitterEntityOf(E);
  if Em <> nil then
  begin
    { idFuncEmitter::Event_Activate: on / off, the particles start over }
    Em.On := not Em.On;
    Em.Emitter.Enabled := Em.On;
    if Em.On then
    begin
      Em.Emitter.StartTime := FTime;
      Em.Emitter.Reset;
    end;
    WritelnLog('Doom3World', 'Emitter %s %s', [E.Name, BoolToStr(Em.On, 'on', 'off')]);
    Exit;
  end;
  if (Cls = 'func_fx') or (E.Value('spawnclass') = 'idEntityFx') then
  begin
    { removed itself when its effect ended (Event_ClearFx) }
    if FFxGone.IndexOf(LowerCase(E.Name)) >= 0 then
      Exit;
    { idEntityFx::Event_Trigger: plays its fx again, ends it (EV_Fx_KillFx)
      after Duration, fires its targets after fxActionDelay }
    F := StartFx(E.Value('fx'), EntityOriginNow(E), E.Rotation, E);
    if F <> nil then
      PostFxEntity(E, FTime + FxDuration(F.Decl), True);
    ActivateTargets(E, E.FloatValue('fxActionDelay', 0));
    Exit;
  end;

  if Cls = 'light' then
  begin
    { idLight::Event_ToggleOnOff: every "count" activations; a "break"
      light breaks on the first toggle (once) }
    if E.IntValue('count', 1) > 1 then
    begin
      if not FCounts.TryGetValue(LowerCase(E.Name), Count) then
        Count := 0;
      Inc(Count);
      if Count < E.IntValue('count', 1) then
      begin
        FCounts.AddOrSetValue(LowerCase(E.Name), Count);
        Exit;
      end;
      FCounts.AddOrSetValue(LowerCase(E.Name), 0);
    end;
    if E.BoolValue('break') and (FBrokenLights.IndexOf(LowerCase(E.Name)) < 0) then
    begin
      BreakLight(E, False);
      Exit;
    end;
    I := FMap.FindLight(E.Name);
    if I >= 0 then
    begin
      { on at its full level, then down by one level at a time }
      if FMap.Light(I).StartOn then
        FMap.SetLightLevel(I, FMap.Light(I).Level - 1)
      else
        FMap.SetLightOn(I, True);
      if FMap.Light(I).StartOn and (FMap.Light(I).Level < FMap.Light(I).Levels) then
        WritelnLog('Doom3World', 'Light %s dimmed to level %d of %d', [E.Name, FMap.Light(I).Level, FMap.Light(I).Levels])
      else
        WritelnLog('Doom3World', 'Light %s %s', [E.Name, BoolToStr(FMap.Light(I).StartOn, 'on', 'off')]);
    end;
    Exit;
  end;

  { by the entityDef's game class }
  SpawnClass := E.Value('spawnclass');
  if (SpawnClass = 'idCameraAnim') or (SpawnClass = 'idCameraView') then
  begin
    { start, or stop when it plays (idCameraAnim::Event_Activate) }
    if FCameraEntity = E then
      StopCamera
    else
      StartCamera(E);
    Exit;
  end;
  if (SpawnClass = 'idMoveable') and (MoveableOf(E) <> nil) then
  begin
    { idMoveable::Event_Activate: starts moving at init_velocity }
    { and turning at init_avelocity, each after its delay }
    ActivateMoveable(MoveableOf(E));
    Exit;
  end;
  if ItemOf(E) <> nil then
  begin
    { idItem::Event_Trigger: a triggerFirst item can be picked up from
      now on, otherwise the player (the activator) picks it up }
    if not ItemOf(E).CanPickUp and E.BoolValue('triggerFirst') then
      ItemOf(E).CanPickUp := True
    else
      PickupItem(ItemOf(E));
    Exit;
  end;
  if SpawnClass = 'idCombatNode' then
  begin
    { idCombatNode::Event_Activate toggles it }
    if CombatNodeOf(E) <> nil then
      CombatNodeOf(E).Disabled := not CombatNodeOf(E).Disabled;
    Exit;
  end;
  if SpawnClass = 'idTrigger_Fade' then
  begin
    { idTrigger_Fade::Event_Trigger: the fade, then its targets when it is
      done (enpro's fade to white fires the relay that fades back) }
    FadeTime := E.FloatValue('fadeTime', 0.5);
    StartFade(E.Vector4Value('fadeColor', Vector4(0, 0, 0, 1)), FadeTime);
    ActivateTargets(E, FadeTime);
    Exit;
  end;
  if SpawnClass = 'idPlayerStart' then
  begin
    { idPlayerStart::Event_TeleportPlayer; with "visualEffect" and a
      "visualView" camera, that view for so many seconds first (the
      player held where it is: Doom 3 puts it at the camera), then the exit
      with a push of "push" units a second along its angle (deltax's and
      delta3's teleporters) }
    View := FindEntity(E.Value('visualView'));
    if (E.FloatValue('visualEffect', 0) > 0) and (View <> nil) and
       (View.Value('spawnclass') = 'idCameraView') and (FCameraEntity = nil) then
    begin
      FTeleportExit := E;
      FTeleportView := View;
      FTeleportExitTime := FTime + E.FloatValue('visualEffect', 0);
      StartCamera(View);
      WritelnLog('Doom3World', 'Teleport to %s through the view %s (%.1f s)',
        [E.Name, View.Name, E.FloatValue('visualEffect', 0)]);
      Exit;
    end;
    FTeleportPending := True;
    FTeleportPos := D3ToCge(E.Origin);
    FTeleportYaw := E.Angle;
    WritelnLog('Doom3World', 'Teleport to %s', [E.Name]);
    Exit;
  end;

  if Cls = 'trigger_relay' then
  begin
    RelayActivated(E, 0);
    Exit;
  end;

  if Cls = 'trigger_count' then
  begin
    { fires its targets every "count" activations }
    if not FCounts.TryGetValue(LowerCase(E.Name), Count) then
      Count := 0;
    Inc(Count);
    if Count >= Max(1, E.IntValue('count', 1)) then
    begin
      Count := 0;
      ActivateTargets(E, E.FloatValue('delay', 0));
    end;
    FCounts.AddOrSetValue(LowerCase(E.Name), Count);
    Exit;
  end;

  if (Cls = 'trigger_once') or (Cls = 'trigger_multiple') or (Cls = 'trigger_hurt') or
     (Cls = 'trigger_flashlight') or (Cls = 'trigger_entityname') or (Cls = 'trigger_touch') or
     (Cls = 'trigger_facing') then
  begin
    for Trig in FTriggers do
      if Trig.Entity = E then
      begin
        { idTrigger_EntityName::Event_Trigger: only its entity activates
          it (the activator here is the player) }
        if (Trig.EntityName <> '') and (Trig.EntityName <> 'player1') then
          Exit;
        if Trig.Kind in [tkHurt, tkTouch] then
          Trig.Disabled := not Trig.Disabled { switched on / off }
        else
        if Trig.WaitingForActivation then
          Trig.WaitingForActivation := False { now it can be touched }
        else
          FireTrigger(Trig);
        Exit;
      end;
    { a trigger without a volume still relays }
    RelayActivated(E, -1);
    Exit;
  end;

  if Cls = 'func_remove' then
  begin
    { idTarget_Remove::Event_Activate: removes its targets, then itself }
    if FRemovedNames.IndexOf(LowerCase(E.Name)) >= 0 then
      Exit;
    for I := 0 to E.Pairs.Count - 1 do
      if Copy(LowerCase(E.Pairs.Names[I]), 1, 6) = 'target' then
        if FindEntity(E.Pairs.ValueFromIndex[I]) <> nil then
          RemoveEntity(FindEntity(E.Pairs.ValueFromIndex[I]));
    RemoveEntity(E);
    Exit;
  end;

  if (Cls = 'target_null') or (Copy(Cls, 1, 5) = 'path_') then
    Exit;

  { tips, objectives, radio chatter, target_* effects (roadmap 5f) }
  { barrels, glass, force fields, explosions... (doom3world_entities.inc) }
  if ActivateMisc(E, Cls, E.Value('spawnclass')) then
    Exit;
  if ActivatePlayerInfo(E, Cls) then
    Exit;

  { a speaker whose sound didn't load: nothing to start or stop }
  Handled := Cls = 'speaker';

  for S in FSpeakers do
    if S.Entity = E then
    begin
      { idSound::Event_Trigger: start / stop }
      if S.Looping then
      begin
        S.On := not S.On;
        if S.On then
          S.Source.Sound := S.Sound
        else
          S.Source.Sound := nil;
      end else
        S.Source.Play(S.Sound);
      Exit;
    end;

  if Cls = 'target_lock' then
  begin
    { idTarget_LockDoor: "locked" 1 locks its target doors, 0 unlocks }
    for I := 0 to E.Pairs.Count - 1 do
      if Copy(LowerCase(E.Pairs.Names[I]), 1, 6) = 'target' then
        for Mover in FMovers do
          if (Mover.Kind = mkDoor) and
             SameText(Mover.Brush.Entity.Name, E.Pairs.ValueFromIndex[I]) then
            LockTeam(Mover, E.IntValue('locked', 1) <> 0);
    Exit;
  end;

  for Mover in FMovers do
    if Mover.Brush.Entity = E then
    begin
      if Mover.Kind = mkDoor then
      begin
        { idDoor::Event_Activate }
        ActivateDoor(Mover);
      end else
        { idRotater: start / stop }
        Mover.Running := not Mover.Running;
      Exit;
    end;

  if FindAnimated(E) <> nil then
  begin
    ActivateAnimated(FindAnimated(E));
    Exit;
  end;
  if FindActor(EntityHandle(E)) <> nil then
  begin
    { idAI::Event_Activate: the script sees AI_ACTIVATED; a "cinematic"
      one's script runs at once, so it doesn't start its anim or show
      itself a frame late }
    FindActor(EntityHandle(E)).SetFlag('AI_ACTIVATED', 1);
    { idAI::Activate: "make sure he's not dormant" (dormantStart = 0:
      3 s more when cut off) }
    FindActor(EntityHandle(E)).Model.ClosedOff := False;
    { idAI::Activate: the player (the activator, or the local player) is
      its enemy when it would attack on activation (idAI::ReactionTo:
      another team, also under notarget; deltax's bernie, woken by the
      trigger the player is teleported onto, goes for the player); not
      while a cinematic hides the player (ReactionTo ignores hidden
      actors: enpro's opening imps, activated behind its cameras, walk
      their path to remimps instead of clawing the player) }
    if D3IsMonster(E) and not PlayerDead and not (CinematicHidesPlayer and CinematicActive) then
      FindActor(EntityHandle(E)).HasEnemy := True;
    if E.BoolValue('cinematic') then
      FScript.UpdateThread(FindActor(EntityHandle(E)).Main, FTime);
    Exit;
  end;

  ME := FMap.FindModelEntity(E.Name);
  { a cinematic character (idAI with "cinematic"): shows up and plays its
    "anim" once, holding the last frame (its AI script's cinematic state) }
  if (ME <> nil) and E.BoolValue('cinematic') and not D3IsMonster(E) then
  begin
    ME.Hidden := False;
    ME.Holder.Exists := True;
    if (E.Value('anim') <> '') and ME.Instance.PlayAnim(E.Value('anim'), False) then
    begin
      { the head plays its own animation of the same name (lip sync) }
      if ME.HeadInstance <> nil then
        ME.HeadInstance.PlayAnim(E.Value('anim'), False);
      WritelnLog('Doom3World', 'Cinematic %s plays "%s"', [E.Name, E.Value('anim')]);
    end;
    Exit;
  end;
  if (ME <> nil) and D3IsMonster(E) then
  begin
    if ME.Hidden then
    begin
      { a hidden monster appears (and is awake) }
      ME.Hidden := False;
      ME.Holder.Exists := True;
      Mon := SpawnMonster(ME);
      Mon.Dormant := False;
    end else
      for Mon in FMonsters do
        if Mon.Model = ME then
          Mon.Dormant := False;
    WritelnLog('Doom3World', 'Monster %s activated', [E.Name]);
    Exit;
  end;

  { func_static, func_animate...: "hide" entities toggle (idStaticEntity) }
  if E.HasKey('hide') then
  begin
    B := FMap.FindBrush(E.Name);
    if B <> nil then
    begin
      B.SetHidden(not B.Hidden);
      Handled := True;
    end;
    if ME <> nil then
    begin
      ME.Hidden := not ME.Hidden;
      ME.Holder.Exists := not ME.Hidden;
      Handled := True;
    end;
  end;
  { idPortalSky::Event_Activate: the sky is seen from it now }
  if Cls = 'info_portalsky' then
  begin
    FPortalSky := E;
    WritelnLog('Doom3World', 'Portal sky from %s', [E.Name]);
    Handled := True;
  end;
  { idBeam::Event_Activate: shown or hidden }
  if Cls = 'func_beam' then
  begin
    B := FMap.FindBrush(E.Name);
    if B <> nil then
      B.SetHidden(not B.Hidden);
    Handled := True;
  end;
  { func_static without "hide": idStaticEntity only toggles its "active"
    state (for its materials' shader parameters), nothing visible here }
  if Cls = 'func_static' then
    Handled := True;
  { idElevator::Event_Activate }
  if (Cls = 'func_elevator') and (ElevatorOf(E) <> nil) then
  begin
    if E.BoolValue('trigger') and (E.IntValue('triggerFloor', 0) <> ElevatorOf(E).CurrentFloor) then
      ElevatorGotoFloor(ElevatorOf(E), E.IntValue('triggerFloor', 0));
    Handled := True;
  end;
  { idMover::Event_Activate: shown, and its own spline started (none of
    the maps' activated movers carry one: le_exis2's teleporter console) }
  if (Cls = 'func_mover') and not Handled then
  begin
    if FMap.FindBrush(E.Name) <> nil then
      FMap.FindBrush(E.Name).SetHidden(False);
    Handled := True;
  end;
  if Cls = 'func_shoot_projectile' then
  begin
    ActivateShooter(E);
    Handled := True;
  end;
  { idFuncPortal::Event_Activate: the portal blocked or open }
  if Cls = 'func_portal' then
  begin
    SetFuncPortal(E, E.Value('cd3_portal_blocked') <> '1');
    Handled := True;
  end;
  if not Handled then
    Unsupported('activating ' + Cls);
end;

procedure TD3Game.UpdateTouchTriggers(const Feet: TVector3);
var
  T: TD3Trigger;
  Touched: array of record
    Trigger: TD3Trigger;
    Handle: Integer;
  end;
  N, I: Integer;
  Mov: TD3Moveable;
  Mon: TD3Monster;
  F: TD3ScriptFunction;

  procedure Add(const Trig: TD3Trigger; const Handle: Integer);
  begin
    if Handle = 0 then
      Exit;
    SetLength(Touched, N + 1);
    Touched[N].Trigger := Trig;
    Touched[N].Handle := Handle;
    Inc(N);
  end;

begin
  N := 0;
  Touched := nil;
  for T in FTriggers do
    if (T.Kind = tkTouch) and not T.Disabled then
    begin
      if (not PlayerDead) and T.Touches(Box3D(
        Feet - Vector3(PlayerRadius, 0, PlayerRadius),
        Feet + Vector3(PlayerRadius, PlayerBodyHeight, PlayerRadius))) then
        Add(T, PlayerHandle);
      for Mov in FMoveables do
        if (Mov.Brush <> nil) and (Mov.Brush.Scene <> nil) and Mov.Brush.Scene.Exists and
           T.Touches(Mov.Brush.Scene.WorldBoundingBox) then
          Add(T, EntityHandle(Mov.Brush.Entity));
      for Mon in FMonsters do
        if (Mon.State <> msDead) and Mon.Model.Holder.Exists and
           T.Touches(Box3D(Mon.Position - Vector3(Mon.Radius, 0, Mon.Radius),
             Mon.Position + Vector3(Mon.Radius, Mon.Height, Mon.Radius))) then
          Add(T, EntityHandle(Mon.Model.Entity));
    end;
  { after the loops: the functions remove entities }
  for I := 0 to N - 1 do
  begin
    T := Touched[I].Trigger;
    if T.Disabled then
      Continue;
    if not T.Logged then
    begin
      T.Logged := True;
      WritelnLog('Doom3World', 'Trigger %s touched by %s', [T.Entity.Name, ScriptEntityName(Touched[I].Handle)]);
    end;
    if T.Entity.HasKey('call') and (FScript <> nil) then
    begin
      { idThread::CallFunction( entity, function ): the entity is its
        first parameter }
      F := FScript.FindFunction(T.Entity.Value('call'));
      if F <> nil then
        FScript.StartThread(F, 0, [D3EntityValue(Touched[I].Handle)])
      else
        WritelnWarning('Doom3World', 'Script function "%s" (called by %s) not found',
          [T.Entity.Value('call'), T.Entity.Name]);
    end;
    { (ActivateTargets would run the "call" again, without the entity) }
    if T.Entity.HasKey('target') and not T.Entity.HasKey('call') then
      ActivateTargets(T.Entity, 0);
  end;
end;

var
  FEventLateOn: Integer = -1;

{ Events that a long frame made late count from their own moment (env
  CD3_EVENT_LATE=0: from the frame's time). }
function TicCeil(const T: Single): Single;
begin
  { the first of Doom 3's 1/60 s game tics at or after T: it notices an
    event (a camera's end, a delayed firing) at its next tic }
  Result := Ceil(T * 60 - 0.001) / 60;
end;

function EventLateOn: Boolean;
begin
  if FEventLateOn < 0 then
    FEventLateOn := Ord(GetEnvironmentVariable('CD3_EVENT_LATE') <> '0');
  Result := FEventLateOn = 1;
end;

var
  { env CD3_TRIGGER_SWEEP=0: the player's triggers touched only where the
    frame ends }
  TriggerSweepOn: Integer = -1;

function TD3Game.PlayerFaces(const T: TD3Trigger): Boolean;
var
  D: TVector3;
begin
  { idTrigger_Multi::CheckFacing: the view's forward against the axis }
  if PlayerViewDir.IsZero then
    Exit(True);
  D := CgeToD3(PlayerViewDir).Normalize;
  Result := RadToDeg(ArcCos(EnsureRange(TVector3.DotProduct(D, T.FacingDir), -1, 1))) <= T.AngleLimit;
end;

procedure TD3Game.ActivateShooter(const E: TD3MapEntity);
var
  I: Integer;
  Target: TD3MapEntity;
begin
  { idFuncShootProjectile::Event_Activate }
  I := 0;
  while (I <= High(FShooters)) and (FShooters[I].Entity <> E) do
    Inc(I);
  if I > High(FShooters) then
  begin
    SetLength(FShooters, I + 1);
    FShooters[I].Entity := E;
    FShooters[I].Active := False;
  end;
  { a stationary one, on, shoots again when triggered }
  if FShooters[I].Active and (FShooters[I].Speed = 0) and (FShooters[I].NextTime < 0) then
  begin
    FShooters[I].NextTime := FTime;
    Exit;
  end;
  FShooters[I].Delay := E.IntValue('spawn_delay_ms', 0) / 1000;
  FShooters[I].Speed := E.FloatValue('speed', 0);
  FShooters[I].DefName := E.Value('def_projectile');
  Target := nil;
  if E.Value('target') <> '' then
    Target := FindEntity(E.Value('target'));
  if Target <> nil then
    FShooters[I].Dir := (Target.Origin - E.Origin).Normalize
  else
  begin
    FShooters[I].Speed := 0;
    FShooters[I].NextTime := -1;
  end;
  FShooters[I].Active := not FShooters[I].Active;
  if FShooters[I].Active then
    FShooters[I].NextTime := FTime;
  WritelnLog('Doom3World', 'Projectile shooter %s %s (%s, speed %g, every %g s)',
    [E.Name, BoolToStr(FShooters[I].Active, 'on', 'off'), FShooters[I].DefName,
     FShooters[I].Speed, FShooters[I].Delay]);
end;

procedure TD3Game.UpdateShooters;
var
  I: Integer;
begin
  { idFuncShootProjectile::Think }
  for I := 0 to High(FShooters) do
    if FShooters[I].Active and (FShooters[I].NextTime >= 0) and (FShooters[I].NextTime <= FTime) and
       (FShooters[I].DefName <> '') then
    begin
      SpawnProjectile(FShooters[I].DefName, FShooters[I].Entity.Name, D3ToCge(FShooters[I].Entity.Origin),
        D3ToCge(FShooters[I].Dir * FShooters[I].Speed));
      if FShooters[I].Speed = 0 then
        FShooters[I].NextTime := -1
      else
        FShooters[I].NextTime := FTime + FShooters[I].Delay;
    end;
end;

procedure TD3Game.UpdateTriggers(const AFeet: TVector3);
var
  Feet, Delta: TVector3;
  PlayerBox: TBox3D;
  T: TD3Trigger;
  Mon: TD3Monster;
  Steps: Integer;
  P: TD3PendingTargets;
  I: Integer;
  OldLate: Single;
  SweepBoxes: array of TBox3D;
  SweepFrom: TVector3;
  SweepN, SweepI: Integer;

  function PlayerTouches(const Trig: TD3Trigger): Boolean;
  var
    J: Integer;
  begin
    for J := 0 to High(SweepBoxes) do
      if Trig.Touches(SweepBoxes[J]) then
        Exit(True);
    Result := False;
  end;

begin
  { the player carried by the mover it stands on (where the view puts it
    after this update; a bigger step is a teleport) }
  Feet := AFeet;
  if (FRideFrom <> nil) and IsRideTransform(FRideFrom) then
  begin
    Delta := FRideFrom.LocalToWorld(FRideLocal) - FRideEye;
    if RideCarries(FRideFrom, FRideEye, Delta) then
      Feet := Feet + Delta;
  end;
  { touches }
  if not PlayerDead and (NoclipTouchesTriggers or not PlayerFlying) then
  begin
    { the feet a unit up: the walk can sink them a little into the floor
      (0.2 at hell's start, whose lava hurt volume ends at the floor: in
      Doom 3 the player stands on it unhurt) }
    PlayerBox := Box3D(
      Feet - Vector3(PlayerRadius, -1, PlayerRadius),
      Feet + Vector3(PlayerRadius, PlayerBodyHeight, PlayerRadius));
    { the frame's move in steps of 8 (up to 256: more is a teleport) }
    if TriggerSweepOn < 0 then
      TriggerSweepOn := Ord(GetEnvironmentVariable('CD3_TRIGGER_SWEEP') <> '0');
    SweepN := 1;
    SweepFrom := Feet;
    if FTriggerFeetSet and (TriggerSweepOn <> 0) then
    begin
      SweepFrom := FTriggerFeet;
      if PointsDistance(SweepFrom, Feet) <= 256 then
        SweepN := Max(1, Ceil(PointsDistance(SweepFrom, Feet) / 8));
    end;
    SetLength(SweepBoxes, SweepN);
    for SweepI := 0 to SweepN - 2 do
      SweepBoxes[SweepI] := PlayerBox.Translate(Lerp((SweepI + 1) / SweepN, SweepFrom, Feet) - Feet);
    SweepBoxes[SweepN - 1] := PlayerBox;
    for T in FTriggers do
      if (T.Kind <> tkTouch) and (not T.Disabled) and (not T.NoTouch) and (not T.WaitingForActivation) and
         (not T.Flashlight) and ((T.EntityName = '') or (T.EntityName = 'player1')) and
         (T.TouchClient or (T.Kind = tkHurt) or (T.EntityName <> '')) and
         (FTime >= T.NextTime) and PlayerTouches(T) and
         ((not T.Facing) or PlayerFaces(T)) then
      begin
        if T.Kind = tkHurt then
        begin
          { idTrigger_Hurt: its def's effects, no direction (no knockback) }
          T.NextTime := FTime + T.Wait;
          DamagePlayer(T.Damage, T.DamageDefName, TVector3.Zero);
        end else
          FireTrigger(T);
      end;
  end;
  FTriggerFeet := Feet;
  FTriggerFeetSet := True;
  { which monsters moved since the last frame: only they touch triggers }
  for Mon in FMonsters do
  begin
    Mon.Moved := (not Mon.TouchPosSet) or (PointsDistance(Mon.Position, Mon.TouchPos) > 0.01);
    Mon.Pushed := False;
    Mon.TouchPos := Mon.Position;
    Mon.TouchPosSet := True;
  end;
  { trigger_entityname: the monster of its name touches it when it moves
    (idAI::AnimMove's TouchTriggers; erebus2's fake vulgars run into the
    one that removes them) }
  for T in FTriggers do
    if (T.EntityName <> '') and (T.EntityName <> 'player1') and (not T.Disabled) and (not T.NoTouch) and
       (not T.WaitingForActivation) and (FTime >= T.NextTime) then
      for Mon in FMonsters do
        if (Mon.State <> msDead) and SameText(Mon.Model.Entity.Name, T.EntityName) and
           Mon.Model.Holder.Exists and not Mon.Model.Dormant and Mon.Moved and
           T.Touches(Box3D(Mon.Position - Vector3(Mon.Radius, 0, Mon.Radius),
             Mon.Position + Vector3(Mon.Radius, Mon.Height, Mon.Radius))) then
        begin
          FireTrigger(T);
          Break;
        end;
  { triggers that other entities touch ("noClient", "anyTouch"): the
    monsters that moved }
  for T in FTriggers do
    if T.TouchOther and not (T.Kind in [tkHurt, tkTouch]) and (T.EntityName = '') and (not T.Disabled) and
       (not T.NoTouch) and (not T.WaitingForActivation) and (not T.Flashlight) and (FTime >= T.NextTime) then
      for Mon in FMonsters do
        if (Mon.State <> msDead) and Mon.Moved and Mon.Model.Holder.Exists and not Mon.Model.Dormant and
           T.Touches(Box3D(Mon.Position - Vector3(Mon.Radius, 0, Mon.Radius),
             Mon.Position + Vector3(Mon.Radius, Mon.Height, Mon.Radius))) then
        begin
          FireTrigger(T);
          Break;
        end;
  { trigger_hurt hurts the monsters in it too (every entity that takes
    damage; one next time for all of them, like Doom 3) }
  for T in FTriggers do
    if (T.Kind = tkHurt) and not T.Disabled and (FTime >= T.NextTime) then
      for Mon in FMonsters do
        { dormant monsters, and ones the player never saw, don't think
          (idAI::Think, idEntity::DoDormantTests), so they touch nothing
          (comm1's waiting cacodemons in a hurt volume); one that stands
          still touches nothing either (idAI::AnimMove: phobos2's
          cinematic dummy in the hunter's arena) }
        if (Mon.State <> msDead) and Mon.Model.Holder.Exists and Mon.Model.Awakened and not Mon.Model.Dormant and
           Mon.Moved and
           T.Touches(Box3D(Mon.Position - Vector3(Mon.Radius, 0, Mon.Radius),
             Mon.Position + Vector3(Mon.Radius, Mon.Height, Mon.Radius))) then
        begin
          T.NextTime := FTime + T.Wait;
          DamageMonster(Mon, T.Damage, T.DamageDefName, TVector3.Zero);
        end;

  UpdateTouchTriggers(Feet);

  { delayed target firings; a bounded number per frame, so a loop of relays
    can't hang the game }
  Steps := 0;
  I := 0;
  while (I < FPending.Count) and (Steps < 1000) do
  begin
    if FPending[I].Time <= FTime then
    begin
      P := FPending[I];
      FPending.Delete(I);
      Inc(Steps);
      { the frame came after the firing's moment: what it starts (a fade, a
        delayed relay) counts from that moment, like Doom 3's tics }
      OldLate := FEventLate;
      if EventLateOn then
        FEventLate := Min(0.5, Max(0, FTime - TicCeil(P.Time)));
      try
        ActivateTargetsNow(P.Entity);
      finally
        FEventLate := OldLate;
      end;
      I := 0; // activations may have added (or removed) items
    end else
      Inc(I);
  end;
end;

function TD3Game.EntityParms(const E: TD3MapEntity): TD3EntityParms;
var
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
begin
  Result := nil;
  if E = nil then
    Exit;
  B := FMap.FindBrush(E.Name);
  if (B <> nil) and (B.Parms <> nil) then
    Exit(B.Parms);
  ME := FMap.FindModelEntity(E.Name);
  if (ME <> nil) and (ME.Instance <> nil) then
    Result := ME.Instance.Parms;
end;

procedure TD3Game.SetEntityParm(const E: TD3MapEntity; const Index: Integer; const Value: Single);
var
  ME: TD3ModelEntity;
begin
  if (Index < 0) or (Index > 11) or (EntityParms(E) = nil) then
    Exit;
  EntityParms(E).Parms[Index] := Value;
  { an md5 model's head shows the same parameters (idActor's head
    entity gets the body's shaderParms) }
  ME := FMap.FindModelEntity(E.Name);
  if (ME <> nil) and (ME.HeadInstance <> nil) then
    ME.HeadInstance.Parms.Parms[Index] := Value;
end;

function TD3Game.TriggerFired(const AName: String): Boolean;
var
  T: TD3Trigger;
begin
  for T in FTriggers do
    if SameText(T.Entity.Name, AName) and (T.NextTime > 0) then
      Exit(True);
  Result := False;
end;

procedure TD3Game.SetFlashlightBeam(const Lit: Boolean; const Dir: TVector3);
begin
  FFlashlightBeamLit := Lit;
  FFlashlightBeamDir := Dir;
end;

procedure TD3Game.UpdateFlashlightTriggers(const Eye: TVector3);
const
  { idWeapon::AlertMonsters traces to the flashlight light's target
    (weapon_flashlight's light is 1280 long on BFG data, ~1200 here) }
  BeamRange = 1200;
var
  T: TD3Trigger;
  Dir: TVector3;
  WallDist, BoxDist: Single;
  Hit: TVector3;
begin
  if (not FFlashlightBeamLit) or PlayerDead or (FFlashlightBeamDir.Length < 0.0001) then
    Exit;
  Dir := FFlashlightBeamDir.Normalize;
  WallDist := -1;
  for T in FTriggers do
    if T.Flashlight and (not T.Disabled) and (not T.NoTouch) and
       (not T.WaitingForActivation) and (FTime >= T.NextTime) and
       T.TryRayEntrance(Hit, Eye, Dir) then
    begin
      BoxDist := PointsDistance(Eye, Hit);
      if T.ContainsPoint(Eye) then
        BoxDist := 0;
      if BoxDist > BeamRange then
        Continue;
      { walls stop the beam (one ray for all triggers) }
      if WallDist < 0 then
        if not MapRay(Eye, Dir, BeamRange, WallDist) then
          WallDist := BeamRange;
      if BoxDist > WallDist + 1 then
        Continue;
      FireTrigger(T);
    end;
end;

function TD3Game.CanSee(const A, B: TVector3): Boolean;
var
  Dist, HitDist: Single;
begin
  { sight is a trace against opaque geometry (MASK_OPAQUE): the pickable
    render geometry and brush entities, not the playerclip / monsterclip
    brushes of the collision model }
  Dist := (B - A).Length;
  if Dist < 1 then
    Exit(True);
  Result := not MapRay(A, (B - A) / Dist, Dist, HitDist);
end;

procedure TD3Game.UpdateMonster(const M: TD3Monster; const SecondsPassed: Single;
  const PlayerPos: TVector3);
var
  ToPlayer, Step, NewPos, Eye, FloorStart, Waypoint: TVector3;
  Dist, FloorDist: Single;
  Hit: TCastleTransform;
begin
  M.StateTime := M.StateTime + SecondsPassed;
  if (M.Actor <> nil) and (M.State <> msDead) then
    Exit;
  if M.State = msDead then
  begin
    { gibbed: the body shrivels to nothing in a second, then goes }
    if M.Gibbed then
    begin
      if FTime - M.GibTime >= GibShrivelTime then
        M.Model.Holder.Exists := False
      else
        M.Model.Instance.SkinScale := 1 - (FTime - M.GibTime) / GibShrivelTime;
      Exit;
    end;
    { a ragdoll falls on its own and stays (a corpse) }
    if M.Ragdoll <> nil then
    begin
      if not M.Ragdoll.Settled then
      begin
        M.Ragdoll.Update(SecondsPassed);
        if M.Ragdoll.Settled then
          WritelnLog('Doom3World', 'Ragdoll of %s settled after %.1f s',
            [M.Model.Entity.Name, M.Ragdoll.SimulatedTime]);
      end;
      Exit;
    end;
    { a flying one falls to the floor first (Doom 3's gravity, 1066) }
    if M.Falling then
    begin
      M.StateTime := 0;
      M.FallSpeed := M.FallSpeed + 1066 * SecondsPassed;
      FloorStart := M.Model.Holder.Translation + Vector3(0, 1, 0);
      Hit := FMap.World.WorldRayCast(FloorStart, Vector3(0, -1, 0), FloorDist);
      if Hit = nil then
        { nothing below: stays }
        M.Falling := False
      else
      if FloorDist - 1 <= M.FallSpeed * SecondsPassed then
      begin
        M.Model.Holder.Translation := FloorStart - Vector3(0, FloorDist, 0);
        M.Falling := False;
      end else
        M.Model.Holder.Translation := M.Model.Holder.Translation - Vector3(0, M.FallSpeed * SecondsPassed, 0);
      Exit;
    end;
    { sink into the floor, then disappear (and stop sinking: it went on
      forever, the monster review found corpses 22000 units down) }
    if M.StateTime > 4 then
    begin
      M.Model.Holder.Exists := False;
      Exit;
    end;
    if M.StateTime > 1.5 then
      M.Model.Holder.Translation := M.Model.Holder.Translation - Vector3(0, 30 * SecondsPassed, 0);
    Exit;
  end;
  if M.PainTime > 0 then
  begin
    M.PainTime := M.PainTime - SecondsPassed;
    { the pain anim over: back to the state's anim }
    if (M.PainTime <= 0) and M.PainAnim then
    begin
      M.PainAnim := False;
      if M.State = msChase then
        M.Model.Instance.PlayAnim('walk')
      else
        M.Model.Instance.PlayAnim('idle');
    end;
  end;

  Eye := M.Position + Vector3(0, M.Height * 0.8, 0);
  ToPlayer := PlayerPos - M.Position;
  ToPlayer.Y := 0;
  Dist := ToPlayer.Length;

  case M.State of
    msIdle:
      if (not M.Dormant) and (not PlayerHiddenFromAI) and not PlayerDead and (Dist < MonsterSightRange) and
         CanSee(Eye, PlayerPos + Vector3(0, PlayerEyeHeight, 0)) then
      begin
        M.State := msChase;
        M.StateTime := 0;
        M.Model.Instance.PlayAnim('walk');
      end;
    msChase:
      begin
        if NoTarget or PlayerDead then
        begin
          M.State := msIdle;
          M.Model.Instance.PlayAnim('idle');
          Exit;
        end;
        if Dist > 0.1 then
          SetMonsterYaw(M, RadToDeg(ArcTan2(-ToPlayer.Z, ToPlayer.X)));
        if Dist <= MonsterMeleeRange then
        begin
          M.State := msAttack;
          M.StateTime := 0;
          M.Model.Instance.PlayAnim('idle');
          Exit;
        end;
        { around walls: towards the next point of the AAS route }
        Waypoint := D3ToCge(RouteWaypoint(M.Route, CgeToD3(M.Position), CgeToD3(PlayerPos), M.Model, M.Radius));
        if M.Route.ClosedOff then
          Exit;
        Step := Waypoint - M.Position;
        Step.Y := 0;
        if Step.Length < 0.5 then
          Step := ToPlayer;
        Step := Step.Normalize;
        if not Step.IsZero then
          Step := D3ToCge(AvoidObstacles(M, CgeToD3(M.Position), CgeToD3(Step),
            Dist, MonsterWalkSpeed * SecondsPassed, SecondsPassed));
        if not Step.IsZero then
          SetMonsterYaw(M, RadToDeg(ArcTan2(-Step.Z, Step.X)));
        M.Model.Holder.Translation := D3ToCge(KeepOffPlayer(M.Model, M, CgeToD3(M.Position),
          CgeToD3(WalkStep(M.Model, M, M.Position, Step, M.Radius, M.Height)), False, TVector3.Zero));
      end;
    msAttack:
      begin
        if NoTarget or PlayerDead then
        begin
          M.State := msIdle;
          M.Model.Instance.PlayAnim('idle');
          Exit;
        end;
        if Dist > MonsterMeleeRange * 1.3 then
        begin
          M.State := msChase;
          M.Model.Instance.PlayAnim('walk');
          Exit;
        end;
        if Dist > 0.1 then
          SetMonsterYaw(M, RadToDeg(ArcTan2(-ToPlayer.Z, ToPlayer.X)));
        M.AttackTimer := M.AttackTimer - SecondsPassed;
        if M.AttackTimer <= 0 then
        begin
          M.AttackTimer := MonsterAttackDelay;
          DamagePlayerByMonster(MonsterDamage, '', FPlayerEye - M.Center);
        end;
      end;
    else ;
  end;
end;

procedure TD3Game.Update(const SecondsPassed: Single; const PlayerEye: TVector3);
var
  P: Integer;
  Mover, Other: TD3Mover;
  Mon: TD3Monster;
  Feet: TVector3;
  PartTimer: TTimerResult;

  { the time since the last call goes to part Index (UpdateParts) }
  procedure Part(const Index: Integer);
  var
    Now: TTimerResult;
  begin
    Now := Timer;
    FUpdateParts[Index] := TimerSeconds(Now, PartTimer);
    PartTimer := Now;
  end;

begin
  PartTimer := Timer;
  Inc(FFrameNum);
  FFireCooldown := Max(0, FFireCooldown - SecondsPassed);
  SinceFire := SinceFire + SecondsPassed;
  FTime := FTime + SecondsPassed;
  FPlayerEye := PlayerEye;
  if PlayerDead then
    FDeadTime := FDeadTime + SecondsPassed;
  Feet := PlayerFeet;
  for Mover in FMovers do
  begin
    { the door's trigger isn't touched in noclip either (idPlayer's
      TouchTriggers): doors stay shut for a flying camera, like Doom 3's }
    if (Mover.Kind = mkDoor) and not Mover.NoTouch and not Mover.Disabled and not PlayerDead and
       (NoclipTouchesTriggers or not PlayerFlying) and
       Mover.TriggerBox.Contains(PlayerEye) and DoorRequirementMet(Mover) then
      OpenTeam(Mover);
    { monsters open doors too (idDoor's trigger touched by an actor): the
      AAS routes them through doorways; like the other triggers only in a
      frame the monster moved (idAI::AnimMove's TouchTriggers): an idle
      one beside a door doesn't keep it open (commoutside's
      monster_demon_imp_19 by da_func_door_26). An open one stays open for
      them (its wait starts again, Use_BinaryMover at position 2), or it
      shut in front of the next one through }
    if (Mover.Kind = mkDoor) and not Mover.NoTouch and not Mover.Disabled and not Mover.Locked then
      for Mon in FMonsters do
        if (Mon.State <> msDead) and Mon.Model.Holder.Exists and Mon.Model.Awakened and not Mon.Model.Dormant and
           (Mon.Moved or Mon.Pushed or not DoorNeedsMove) and
           Mover.TriggerBox.Contains(Mon.Center) then
        begin
          if Mover.State = dsClosed then
            WritelnLog('Doom3World', 'Door %s: %s opens it (%s)', [Mover.Brush.Entity.Name,
              Mon.Model.Entity.Name, BoolToStr(Mon.Model.Dormant, 'dormant', 'awake')]);
          OpenTeam(Mover);
          Break;
        end;
    { touching a locked one sounds (idDoor's sndTrigger, half the trigger) }
    if (Mover.Kind = mkDoor) and Mover.Locked and (FTime > Mover.NextLockedSound) and not PlayerDead and
       (NoclipTouchesTriggers or not PlayerFlying) and
       Mover.TriggerBox.Grow(-0.5 * Mover.Brush.Entity.FloatValue('triggersize', 60)).Contains(PlayerEye) then
    begin
      for Other in FMovers do
        if (Other = Mover) or (Mover.Team <> '') and (Other.Team = Mover.Team) then
          Other.NextLockedSound := FTime + 10;
      PlaySoundAt(Mover.Brush.Entity.Value('snd_locked'), Mover.Brush.Scene.WorldBoundingBox.Center);
      WritelnLog('Doom3World', 'Door %s is locked', [Mover.Brush.Entity.Name]);
    end;
    if (Mover.Kind = mkDoor) and Mover.Continuous and (Mover.ActivateAt >= 0) and (FTime >= Mover.ActivateAt) then
    begin
      Mover.ActivateAt := -1;
      ActivateDoor(Mover);
    end;
    Mover.Update(SecondsPassed * WorldTimeScale);
    if Mover.Kind = mkDoor then
      UpdateDoorAreas(Mover);
    if Mover.JustClosed then
    begin
      Mover.JustClosed := False;
      ActivateKeyed(Mover.Brush.Entity, 'triggerClosed');
      if Mover.Continuous and not Mover.Disabled and (Mover.Wait >= 0) then
        Mover.ActivateAt := FTime + Mover.Wait;
    end;
    if Mover.JustOpened then
    begin
      ActivateKeyed(Mover.Brush.Entity, 'triggerOpened');
      { idDoor fires its targets each time it is fully open (mc_underground's
        func_door_74 starts the invasion) }
      Mover.JustOpened := False;
      if Mover.Brush.Entity.Value('target') + Mover.Brush.Entity.Value('target0') +
         Mover.Brush.Entity.Value('target1') <> '' then
        WritelnLog('Doom3World', 'Door %s open: fires its targets', [Mover.Brush.Entity.Name]);
      ActivateTargets(Mover.Brush.Entity);
    end;
    { a shut door closes its area portal (like idDoor) }
    if FMap.Portals <> nil then
      for P in Mover.Portals do
        FMap.Portals.PortalClosed[P] := (Mover.State = dsClosed) and not Mover.StartOpen;
  end;
  UpdateMountedFlashlight(SecondsPassed);
  Part(0);
  UpdateElevators;
  UpdateShakes;
  UpdateLightSounds;
  UpdateScriptLights;
  UpdateBurns;
  UpdateSoundOcclusion;
  UpdateSoundFades;
  if not ScriptsPaused then
    UpdateScriptMovers;
  UpdateAttachments;
  UpdateBindings;
  UpdateClaws(SecondsPassed);
  UpdateHangingFigures(SecondsPassed);
  UpdateLightBindings;
  UpdateMoverCrush;
  Part(1);
  UpdateMoveables(SecondsPassed * WorldTimeScale);
  Part(2);
  UpdateMisc(SecondsPassed * WorldTimeScale);
  UpdateShatters(SecondsPassed * WorldTimeScale);
  UpdateThrownMoveables;
  UpdateAir(SecondsPassed);
  FMap.AnimTimeScale := WorldTimeScale;
  UpdateItems;
  UpdatePowerUps;
  UpdateStamina(SecondsPassed);
  UpdateCamera;
  UpdateTeleportExit;
  UpdateLightFades;
  UpdateAnimated;
  Part(3);
  UpdateProjectiles(SecondsPassed * WorldTimeScale);
  Part(4);
  UpdateBrass(SecondsPassed);
  Part(5);
  UpdateFxEntities;
  UpdateShooters;
  UpdateParticles;
  Part(6);
  UpdatePvs(PlayerEye);
  Part(7);
  for Mon in FMonsters do
    if not CheckDormant(Mon.Model) then
      UpdateMonster(Mon, SecondsPassed * WorldTimeScale, Feet);
  Part(8);
  UpdateTriggers(Feet);
  UpdateFlashlightTriggers(PlayerEye);
  Part(9);
  if (FScript <> nil) and not ScriptsPaused then
    UpdateActors(SecondsPassed * WorldTimeScale);
  TrackMonsters(SecondsPassed);
  Part(10);
  UpdateGuiFocus;
  UpdateTalkFocus;
  UpdateGuiCommands;
  UpdatePlayerInfo;
  Part(11);
  UpdateWeapon(SecondsPassed);
  if (FScript <> nil) and not ScriptsPaused then
  begin
    WeaponScriptTics(SecondsPassed);
    MoverWaitTics(SecondsPassed * WorldTimeScale);
    Part(12);
    FScript.Update(FTime);
  end;
  Part(13);
  UpdateSkipping;
  { after its script: a shot of this frame shows its flash now }
  UpdateWeaponView(SecondsPassed);
  UpdatePlayerModel(SecondsPassed);
  { brass due after a launch (ejectBrassDelay), from where the weapon is
    now }
  if (FBrassDue >= 0) and (FTime >= FBrassDue) then
  begin
    FBrassDue := -1;
    if FWeapon <> nil then
      EjectBrass(FWeapon);
  end;
  Part(14);
end;

function TD3Game.UpdateParts: String;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to UpdatePartCount - 1 do
    if FUpdateParts[I] >= 0.005 then
      Result := Result + Format(' %s %.2f', [UpdatePartName[I], FUpdateParts[I]]);
end;

function TD3Game.UpdatePartTime(const I: Integer): Single;
begin
  Result := FUpdateParts[I];
end;

procedure TD3Game.SpawnPlayerModel;
var
  Decl: TD3ModelDecl;
  Md5: TD3Md5Model;
begin
  if (FPlayerDef = nil) or (FPlayerModel <> nil) then
    Exit;
  Decl := Decls.ModelDecl(FPlayerDef.Values['model']);
  if Decl = nil then
    Exit;
  Md5 := Md5Cache.Model(Decl.Mesh);
  if Md5 = nil then
    Exit;
  FPlayerModel := TD3Md5Instance.Create(Md5, Decl.Anims, PlayerSkinName);
  { idAnimator's channels: the torso plays the weapon's anims }
  FPlayerModel.SetTorsoChannel(Decl.Channels.Values['torso']);
  FTorsoState := tsNone;
  { the game moves the body (walk anims would carry it away) }
  FPlayerModel.LockOrigin := True;
  FPlayerModel.Scene.Collides := False;
  FPlayerModel.Scene.Pickable := False;
  FPlayerModel.Scene.Translation := D3ToCge(Decl.Offset);
  FPlayerHolder := TCastleTransform.Create(nil);
  FPlayerHolder.SetTransient;
  FPlayerHolder.Name := 'PlayerBody';
  FPlayerHolder.Collides := False;
  FPlayerHolder.Pickable := False;
  FPlayerHolder.Add(FPlayerModel.Scene);
  FPlayerHolder.Exists := False;
  FMap.Add(FPlayerHolder);
  WritelnLog('Doom3World', 'Player model "%s" (skin "%s")', [Decl.Mesh, PlayerSkinName]);
end;

function TD3Game.PlayerSkinName: String;
var
  Base: String;
begin
  Result := '';
  if FPlayerDef = nil then
    Exit;
  Base := FPlayerDef.Values['skin'];
  Result := Base;
  { idPlayer's influenceSkin (target_setinfluence's skinVision) }
  if (FInfluenceSkin <> '') and (Decls.Skin(FInfluenceSkin) <> nil) then
    Result := FInfluenceSkin
  else
  if PowerUpActive(PowerupInvisibility) and (FPlayerDef.Values['skin_invisibility'] <> '') then
    Result := FPlayerDef.Values['skin_invisibility']
  else
  if PowerUpActive(PowerupBerserk) and (Base <> '') and (Decls.Skin(Base + '_berserk') <> nil) then
    Result := Base + '_berserk';
end;

function TD3Game.PlayerBodyAnim(const Base: String; const Prefixed: Boolean): String;
begin
  { idActor::GetAnim: the weapon's "<prefix>_<anim>" first }
  Result := '';
  if FPlayerModel = nil then
    Exit;
  if (FTorsoPrefix <> '') and FPlayerModel.HasAnim(FTorsoPrefix + '_' + Base) then
    Exit(FTorsoPrefix + '_' + Base);
  if not Prefixed and FPlayerModel.HasAnim(Base) then
    Result := Base;
end;

function TD3Game.PlayerLegsAnim: String;
var
  Axis: TMatrix3;
  Fwd, Left: Single;
  Running: Boolean;

  function First(const Names: array of String): String;
  var
    N: String;
  begin
    for N in Names do
      if PlayerBodyAnim(N, False) <> '' then
        Exit(PlayerBodyAnim(N, False));
    Result := '';
  end;

begin
  { ai_player.script's legs states: by the move in view space (forward,
    backward, strafing), running over the walking speed, crouched; in the
    air jump / fall }
  Axis := PlayerViewAxis;
  Fwd := FPlayerVelocity.X * Axis.Data[0, 0] + FPlayerVelocity.Y * Axis.Data[0, 1];
  Left := FPlayerVelocity.X * Axis.Data[1, 0] + FPlayerVelocity.Y * Axis.Data[1, 1];
  Running := FXYSpeed > 170;
  Result := '';
  if (PlayerJumping or FFalling) and not FCrouched then
    Result := First(['fall', 'jump']);
  if (Result = '') and FCrouched then
  begin
    if (FXYSpeed > 20) and (Fwd < -Abs(Left)) then
      Result := First(['crouch_walk_backwards', 'crouch_walk'])
    else
    if FXYSpeed > 20 then
      Result := First(['crouch_walk'])
    else
      Result := First(['crouch']);
  end;
  if (Result = '') and (FXYSpeed > 20) then
  begin
    if Abs(Fwd) >= Abs(Left) then
    begin
      if Fwd >= 0 then
      begin
        if Running then
          Result := First(['run_forward', 'run', 'walk'])
        else
          Result := First(['walk']);
      end else
      if Running then
        Result := First(['run_backwards', 'walk_backwards', 'walk'])
      else
        Result := First(['walk_backwards', 'walk']);
    end else
    if Left > 0 then
    begin
      if Running then
        Result := First(['run_strafe_left', 'walk_strafe_left', 'walk'])
      else
        Result := First(['walk_strafe_left', 'walk']);
    end else
    if Running then
      Result := First(['run_strafe_right', 'walk_strafe_right', 'walk'])
    else
      Result := First(['walk_strafe_right', 'walk']);
  end;
  if Result = '' then
    Result := First(['idle']);
  if Result = '' then
    Result := 'idle';
end;

procedure TD3Game.UpdatePlayerTorso(const SecondsPassed: Single);

  procedure Play(const State: TD3TorsoState; const Bases: array of String; const Loop: Boolean);
  var
    B, Anim: String;
  begin
    for B in Bases do
    begin
      Anim := PlayerBodyAnim(B, True);
      if (Anim <> '') and FPlayerModel.PlayTorsoAnim(Anim, Loop) then
      begin
        FTorsoState := State;
        if State <> tsIdle then
          WritelnLog('Doom3World', 'Player torso plays %s', [Anim]);
        Exit;
      end;
    end;
    { no such anim: the body's anim plays on the torso too }
    FPlayerModel.PlayTorsoAnim('');
    FTorsoState := State;
  end;

var
  Prefix: String;
begin
  if not FPlayerModel.HasTorsoChannel or PlayerDead or FBodyTransition then
  begin
    if FTorsoState <> tsNone then
      FPlayerModel.PlayTorsoAnim('');
    FTorsoState := tsNone;
    FPlayerFired := False;
    Exit;
  end;
  { idPlayer's animPrefix: the weapon's def without "weapon_" }
  Prefix := '';
  if FWeapon <> nil then
  begin
    Prefix := LowerCase(FWeapon.DefName);
    if Copy(Prefix, 1, 7) = 'weapon_' then
      Delete(Prefix, 1, 7);
  end;
  if Prefix <> FTorsoPrefix then
  begin
    FTorsoPrefix := Prefix;
    FTorsoState := tsNone;
  end;
  FTorsoPainAge := FTorsoPainAge + SecondsPassed;
  { the events: a shot (Torso_Fire), a reload, a switch, a hit }
  if FPlayerFired then
  begin
    FPlayerFired := False;
    Play(tsFire, ['fire1', 'fire', 'punch_right', 'throw'], False);
  end else
  if (FWeapon <> nil) and (FWeapon.Status = wsReload) and (FTorsoState <> tsReload) then
    Play(tsReload, ['reload', 'reload_start'], False)
  else
  if (FWeapon <> nil) and (FWeapon.Status = wsLowering) and (FTorsoState <> tsLower) then
    Play(tsLower, ['lower'], False)
  else
  if (FWeapon <> nil) and (FWeapon.Status = wsRising) and (FTorsoState <> tsRaise) then
    Play(tsRaise, ['raise'], False)
  else
  if (SinceDamage < 0.1) and (FTorsoPainAge > 0.25) and (FTorsoState in [tsIdle, tsAim, tsNone]) then
  begin
    FTorsoPainAge := 0;
    Play(tsPain, ['pain_chest', 'pain'], False);
  end else
  if (FTorsoState = tsFire) and FPlayerModel.TorsoAnimFinished then
    Play(tsAim, ['aim'], False)
  else
  if (FTorsoState = tsNone) or
     ((FTorsoState in [tsAim, tsReload, tsRaise, tsPain]) and FPlayerModel.TorsoAnimFinished) or
     ((FTorsoState = tsLower) and (FWeapon <> nil) and (FWeapon.Status <> wsLowering)) then
    Play(tsIdle, ['idle'], True);
end;

procedure TD3Game.UpdatePlayerModel(const SecondsPassed: Single);
var
  Anim: String;
  Frac: Single;
begin
  if FPlayerModel = nil then
    Exit;
  if not SameText(PlayerSkinName, FPlayerModel.SkinName) then
  begin
    WritelnLog('Doom3World', 'Player skin "%s"', [PlayerSkinName]);
    FPlayerModel.SetSkin(PlayerSkinName);
  end;
  FPlayerHolder.Exists := ThirdPersonActive and not CinematicActive and not FPlayerGibbed;
  FPlayerModel.Shown := FPlayerHolder.Exists;
  if not FPlayerHolder.Exists then
  begin
    { unseen: no transition to play when it shows }
    FBodyCrouched := FCrouched;
    FBodyTransition := False;
    Exit;
  end;
  { a ragdoll moves on its own: the body stays where it fell }
  if FRagdoll <> nil then
  begin
    if not FRagdoll.Settled then
    begin
      FRagdoll.Update(SecondsPassed);
      if FRagdoll.Settled then
        WritelnLog('Doom3World', 'Player body ragdoll settled after %.1f s', [FRagdoll.SimulatedTime]);
    end;
    UpdateWorldWeapon;
    Exit;
  end;
  FPlayerHolder.Translation := PlayerFeet;
  SetD3Rotation(FPlayerHolder, AnglesMatrix(Vector3(0, D3DirYaw(CgeToD3(PlayerViewDir)), 0)));
  { idPlayer::AdjustBodyAngles: the torso's and legs' synced anims (aim
    down, straight, up) weighted by the view's pitch }
  Frac := EnsureRange(D3DirPitch(CgeToD3(PlayerViewDir)) / 90, -1, 1);
  if Frac > 0 then
    FPlayerModel.SyncWeights := Vector3(Frac, 1 - Frac, 0)
  else
    FPlayerModel.SyncWeights := Vector3(0, 1 + Frac, -Frac);
  { the legs' anim by the speed (idPlayer's legs states: run over the
    walking speed, walk, idle; crouched crouch_walk, crouch); dead the
    death anim once, holding its last frame (Doom 3 has a ragdoll) }
  if PlayerDead and RagdollEnabled and (FPlayerDef <> nil) and (FPlayerDef.Values['ragdoll'] <> '') then
  begin
    { idPlayer::Killed: StartRagdoll }
    StartRagdoll;
    if FRagdoll <> nil then
    begin
      FRagdoll.Update(SecondsPassed);
      Exit;
    end;
  end;
  if PlayerDead then
  begin
    if (FPlayerAnim <> 'death') and FPlayerModel.PlayAnim('death', False) then
    begin
      FPlayerAnim := 'death';
      WritelnLog('Doom3World', 'Player body plays death');
    end;
  end else
  begin
    { crouching / standing up: crouch_down / crouch_up once (Doom 3's
      player script Legs_Crouch / Legs_Uncrouch), then the loops }
    if FBodyCrouched <> FCrouched then
    begin
      FBodyCrouched := FCrouched;
      Anim := BoolToStr(FCrouched, 'crouch_down', 'crouch_up');
      FBodyTransition := FPlayerModel.HasAnim(Anim) and FPlayerModel.PlayAnim(Anim, False);
      if FBodyTransition then
      begin
        FPlayerAnim := Anim;
        WritelnLog('Doom3World', 'Player body plays %s', [Anim]);
      end;
    end;
    if FBodyTransition and FPlayerModel.AnimFinished then
      FBodyTransition := False;
  end;
  if not PlayerDead and not FBodyTransition then
  begin
    Anim := PlayerLegsAnim;
    if (Anim <> FPlayerAnim) and FPlayerModel.PlayAnim(Anim) then
      FPlayerAnim := Anim;
  end;
  UpdatePlayerTorso(SecondsPassed);
  FPlayerModel.Update(SecondsPassed);
  UpdateWorldWeapon;
end;

destructor TD3Brass.Destroy;
begin
  if Trail <> nil then
  begin
    Trail.Stopped := True;
    Trail.Persistent := False;
  end;
  if (Scene <> nil) and (Holder <> nil) then
    Holder.Remove(Scene);
  FreeAndNil(Scene);
  FreeAndNil(Holder);
  inherited Destroy;
end;

{ The node of a ray's hit that has the triangle. Not TRayCollision.Info: that
  skips transient items, which all the map's scenes are, and returns their
  parent without a triangle. }
function HitTriangleNode(const R: TRayCollision; out Node: TRayCollisionNode): Boolean;
var
  I: Integer;
begin
  for I := 0 to R.Count - 1 do
    if (R[I].Triangle <> nil) and (R[I].Item <> nil) then
    begin
      Node := R[I];
      Exit(True);
    end;
  Result := False;
end;

function TD3Game.WorldHit(const From, Dir: TVector3; const MaxDist: Single;
  out Distance: Single; out N: TVector3): Boolean;
var
  R: TRayCollision;
  Node: TRayCollisionNode;
begin
  Result := False;
  Distance := MaxDist;
  N := -Dir;
  { ragdolls' particles, casings and gibs ask this many times a frame }
  R := MapRayCollision(From, Dir, MaxDist);
  if R = nil then
    Exit;
  try
    Distance := R.Distance;
    Result := Distance <= MaxDist;
    if Result and HitTriangleNode(R, Node) then
    begin
      N := Node.Item.LocalToWorldDirection(Node.Triangle^.SceneSpace.Normal);
      if N.IsZero then
        N := -Dir
      else
      begin
        N := N.Normalize;
        if TVector3.DotProduct(N, Dir) > 0 then
          N := -N;
      end;
    end;
  finally
    R.Free;
  end;
end;

function TD3Game.ScriptTrace(const Start, Stop: TVector3; const Pass: Integer;
  out Fraction: Single; out Normal: TVector3; out Entity: Integer): Boolean;
var
  PassName: String;

  { the entity a hit transform belongs to ('' for the map's own surfaces) }
  function OwnerName(const R: TRayCollision): String;
  var
    K: Integer;
  begin
    Result := '';
    for K := 0 to R.Count - 1 do
    begin
      Result := NameOfTransform(R[K].Item);
      if Result <> '' then
        Exit;
    end;
  end;

  { Name is the pass entity, or bound to it (through its masters) }
  function Passed(const Name: String): Boolean;
  var
    T: TCastleTransform;
    Bnd: TD3Binding;
    Depth: Integer;
  begin
    Result := False;
    if (PassName = '') or (Name = '') then
      Exit;
    T := TransformOf(Name);
    for Depth := 0 to 16 do
    begin
      if T = nil then
        Exit;
      if SameText(NameOfTransform(T), PassName) then
        Exit(True);
      Bnd := FindBinding(T);
      if Bnd = nil then
        Exit;
      T := Bnd.Parent;
    end;
  end;

var
  From, Dir, CgeDir: TVector3;
  Len, Done: Single;
  R: TRayCollision;
  Node: TRayCollisionNode;
  Name: String;
  Steps: Integer;
begin
  Result := False;
  Fraction := 1;
  Normal := TVector3.Zero;
  Entity := 0;
  Dir := Stop - Start;
  Len := Dir.Length;
  if Len < 0.01 then
    Exit;
  PassName := ScriptEntityName(Pass);
  CgeDir := D3ToCge(Dir / Len);
  From := D3ToCge(Start);
  Done := 0;
  for Steps := 1 to 8 do
  begin
    R := MapRayCollision(From, CgeDir, Len - Done);
    if R = nil then
      Exit;
    try
      if R.Distance > Len - Done then
        Exit;
      Name := OwnerName(R);
      if Passed(Name) then
      begin
        { on through it }
        Done := Done + R.Distance + 0.5;
        From := From + CgeDir * (R.Distance + 0.5);
        if Done >= Len then
          Exit;
        Continue;
      end;
      Result := True;
      Fraction := EnsureRange((Done + R.Distance) / Len, 0, 1);
      if HitTriangleNode(R, Node) then
        Normal := CgeToD3(Node.Item.LocalToWorldDirection(Node.Triangle^.SceneSpace.Normal)).Normalize;
      if Name <> '' then
        Entity := ScriptFindEntity(Name)
      else
        Entity := ScriptFindEntity('world');
      Exit;
    finally
      R.Free;
    end;
  end;
end;

function TD3Game.EjectBrass(const W: TD3Weapon): Boolean;
const
  { idDebris' at most (older casings go first) }
  MaxBrass = 32;
var
  Def: TStringList;
  Joint, Fwd, Left, Up: TVector3;
  Axis: TMatrix3;
  Source: String;
  B: TD3Brass;
begin
  Result := False;
  if (W = nil) or (W.BrassDef = '') or not ShowBrass or PlayerDead then
    Exit;
  { the world model's eject joint in third person (ejectJointWorld), else
    the view model's (ejectJointView); none: no brass }
  if ThirdPersonActive and (W.World <> nil) and W.WorldHolder.Exists and
     W.World.JointPosition('eject', Joint) then
  begin
    Joint := W.World.Scene.LocalToWorld(Joint);
    Source := 'world';
  end else
  if (W.View <> nil) and W.View.JointPosition('eject', Joint) then
  begin
    Joint := W.View.Scene.LocalToWorld(Joint);
    Source := 'view';
  end else
    Exit;
  Def := Decls.EntityDef(W.BrassDef);
  if Def = nil then
    Exit;
  { idWeapon::Event_EjectBrass: 40 * (forward + left + up) of the view,
    spinning at random (idDebris: fuse, bouncyness, snd_bounce) }
  Axis := PlayerViewAxis;
  Fwd := Vector3(Axis.Data[0, 0], Axis.Data[0, 1], Axis.Data[0, 2]);
  Left := Vector3(Axis.Data[1, 0], Axis.Data[1, 1], Axis.Data[1, 2]);
  Up := Vector3(Axis.Data[2, 0], Axis.Data[2, 1], Axis.Data[2, 2]);
  B := SpawnDebris(Def, Joint, D3ToCge((Fwd + Left + Up) * 40) + D3ToCge(FPlayerVelocity),
    Vector3(RandomFloatRange(-1, 1), RandomFloatRange(-1, 1), RandomFloatRange(-1, 1)) * RadToDeg(10),
    D3DirYaw(CgeToD3(PlayerViewDir)), 0);
  if B = nil then
    Exit;
  WritelnLog('Doom3World', 'Brass of %s from the %s model at %s', [W.DefName, Source,
    CgeToD3(Joint).ToString]);
  Result := True;
end;

procedure TD3Game.UpdateBrass(const SecondsPassed: Single);
const
  MaxStep = 1 / 60;
var
  Steps, I: Integer;
begin
  { in steps of at most 1/60 s: with long frames (software rendering) the
    gravity of one frame kept the bounces above the resting speed }
  Steps := Max(1, Ceil(SecondsPassed / MaxStep));
  for I := 1 to Steps do
    UpdateBrassStep(SecondsPassed / Steps);
end;

procedure TD3Game.UpdateBrassStep(const SecondsPassed: Single);
const
  Gravity = 1066;
var
  I: Integer;
  B: TD3Brass;
  Step, Dir, N, V: TVector3;
  Len, Dist, Vn: Single;
begin
  for I := FBrass.Count - 1 downto 0 do
  begin
    B := FBrass[I];
    if FTime >= B.FuseEnd then
    begin
      FBrass.Delete(I);
      Continue;
    end;
    if B.Resting or (SecondsPassed <= 0) then
      Continue;
    V := B.Velocity - Vector3(0, Gravity * SecondsPassed, 0);
    Step := V * SecondsPassed;
    Len := Step.Length;
    if Len < 0.0001 then
      Continue;
    Dir := Step / Len;
    if WorldHit(B.Position, Dir, Len + 0.5, Dist, N) then
    begin
      { bounce: the normal part back times bouncyness, the rest slowed }
      B.Position := B.Position + Dir * Max(0, Dist - 0.5);
      Vn := TVector3.DotProduct(V, N);
      V := (V - N * Vn) * 0.7 - N * (Vn * B.Bounce);
      if (Abs(Vn) > 60) and (B.BounceSound <> '') and (FTime >= B.NextSound) then
      begin
        PlaySoundAt(B.BounceSound, B.Position);
        B.NextSound := FTime + 0.1;
      end;
      { on a floor, slow: it lies there }
      if (N.Y > 0.7) and (V.Length < 40) then
      begin
        B.Resting := True;
        V := TVector3.Zero;
        B.Angles := Vector3(0, B.Angles.Y, 90);
        WritelnLog('Doom3World', '%s lands at %s', [B.Kind, CgeToD3(B.Position).ToString]);
        if B.Trail <> nil then
        begin
          B.Trail.Stopped := True;
          B.Trail.Persistent := False;
          B.Trail := nil;
        end;
      end;
    end else
      B.Position := B.Position + Step;
    B.Velocity := V;
    if not B.Resting then
      B.Angles := B.Angles + B.AngularVelocity * SecondsPassed;
    B.Holder.Translation := B.Position;
    SetD3Rotation(B.Holder, AnglesMatrix(B.Angles));
  end;
end;

function TD3Game.CreateRagdoll(const Instance: TD3Md5Instance; const RagdollName: String): TD3Ragdoll;
begin
  Result := nil;
  if (Instance = nil) or (RagdollName = '') or not RagdollEnabled then
    Exit;
  Result := TD3Ragdoll.Create(Instance, ArticulatedFigure(RagdollName), @WorldHit);
end;

procedure TD3Game.MonsterKilledTargets(const Mon: TD3Monster);
var
  K: Integer;
  Has: Boolean;
begin
  { idAI::Killed: ActivateTargets( attacker ). Maps chain their spawns so:
    alphalabs2's maggot_11 -> trigger_relay_119 -> two zombies, delta5's
    ticks each bring the next one; none came before }
  if (Mon.Model = nil) or (Mon.Model.Entity = nil) then
    Exit;
  Has := False;
  for K := 0 to Mon.Model.Entity.Pairs.Count - 1 do
    if Copy(LowerCase(Mon.Model.Entity.Pairs.Names[K]), 1, 6) = 'target' then
      Has := True;
  if not Has then
    Exit;
  WritelnLog('Doom3World', '%s died: fires its targets', [Mon.Model.Entity.Name]);
  ActivateTargets(Mon.Model.Entity);
end;

function TD3Game.MonsterDeathModel(const Mon: TD3Monster): Boolean;
var
  Value: String;
  Def: TStringList;
begin
  { idAI::Killed: "model_death" (the lost soul's lostsoul_pop.prt) replaces
    the model, which stays where it died: no ragdoll, no fall }
  Result := False;
  if (Mon.Model = nil) or not Mon.Model.Holder.Exists then
    Exit;
  Value := Mon.Model.Entity.Value('model_death');
  if Value = '' then
  begin
    Def := Decls.EntityDef(Mon.Model.Entity.ClassName_);
    if Def <> nil then
      Value := Def.Values['model_death'];
  end;
  if Value = '' then
    Exit;
  Result := True;
  Mon.Falling := False;
  if SameText(ExtractFileExt(Value), '.prt') then
    EmitSmoke(ChangeFileExt(Value, ''), Mon.Model.Entity.Name + ' model_death',
      Mon.Position + Vector3(0, Mon.Height / 2, 0), AxisFromDirection(Vector3(0, 0, 1)));
  Mon.Model.Holder.Pickable := False;
  Mon.Model.Holder.Exists := False;
  Mon.Model.DiedIntoModel := True;
  WritelnLog('Doom3World', '%s dies into %s', [Mon.Model.Entity.Name, Value]);
end;

procedure TD3Game.MonsterRagdoll(const Mon: TD3Monster; const Direction: TVector3);
var
  Key: String;
  Def: TStringList;
  Push: TVector3;
begin
  if (Mon.Ragdoll <> nil) or (Mon.Model = nil) or (Mon.Model.Instance = nil) or
     not Mon.Model.Holder.Exists then
    Exit;
  Key := Mon.Model.Entity.Value('ragdoll');
  if Key = '' then
  begin
    Def := Decls.EntityDef(Mon.Model.Entity.ClassName_);
    if Def <> nil then
      Key := Def.Values['ragdoll'];
  end;
  Mon.Ragdoll := CreateRagdoll(Mon.Model.Instance, Key);
  if Mon.Ragdoll = nil then
    Exit;
  { a corpse can't be shot, nor stop its own particles }
  Mon.Model.Holder.Pickable := False;
  Mon.Model.Instance.Scene.Pickable := False;
  { pushed along the killing hit, else away from the player }
  Push := Direction;
  Push.Y := 0;
  if Push.IsZero then
  begin
    Push := Mon.Position - FPlayerEye;
    Push.Y := 0;
  end;
  if not Push.IsZero then
    Push := Push.Normalize * 120;
  Mon.Ragdoll.Launch(TVector3.Zero, Push, Mon.Position.Y, Mon.Height);
  WritelnLog('Doom3World', 'Ragdoll of %s: %s', [Mon.Model.Entity.Name, Mon.Ragdoll.Description]);
end;

procedure TD3Game.StartRagdoll;
var
  Back: TVector3;
begin
  { idPlayer::Killed: StartRagdoll; pushed by the last hit and tipping
    backwards (it falls over, not in a heap), growing with the height }
  FRagdoll := CreateRagdoll(FPlayerModel, FPlayerDef.Values['ragdoll']);
  if FRagdoll = nil then
    Exit;
  Back := -PlayerViewDir;
  Back.Y := 0;
  if not Back.IsZero then
    Back := Back.Normalize;
  FRagdoll.Launch(D3ToCge(FPlayerVelocity), FLastDamageDir * 150 + Back * 60, PlayerFeet.Y, 74);
  WritelnLog('Doom3World', 'Player body ragdoll: %s', [FRagdoll.Description]);
end;

procedure TD3Game.SpawnWorldWeapon(const W: TD3Weapon);
var
  Decl: TD3ModelDecl;
  Md5: TD3Md5Model;
begin
  if (FPlayerModel = nil) or (W.Def = nil) then
    Exit;
  Decl := Decls.ModelDecl(W.Def.Values['model_world']);
  if Decl = nil then
    Exit;
  Md5 := Md5Cache.Model(Decl.Mesh);
  if Md5 = nil then
    Exit;
  W.AttachJoint := W.Def.Values['joint_attach'];
  W.World := TD3Md5Instance.Create(Md5, Decl.Anims, Decl.Skin);
  W.World.Scene.Collides := False;
  W.World.Scene.Pickable := False;
  W.World.Scene.Translation := D3ToCge(Decl.Offset);
  W.WorldHolder := TCastleTransform.Create(nil);
  W.WorldHolder.SetTransient;
  W.WorldHolder.Name := 'WorldWeapon';
  W.WorldHolder.Collides := False;
  W.WorldHolder.Pickable := False;
  W.WorldHolder.Add(W.World.Scene);
  FPlayerHolder.Add(W.WorldHolder);
  WritelnLog('Doom3World', 'Weapon %s world model "%s" on joint "%s"', [W.DefName, Decl.Mesh, W.AttachJoint]);
end;

procedure TD3Game.UpdateWorldWeapon;
var
  M: TMatrix4;
  T, Scale, Fwd: TVector3;
  R: TVector4;
begin
  if (FWeapon = nil) or (FWeapon.WorldHolder = nil) then
    Exit;
  { shown while the view weapon is (raised), not dead (idPlayer drops it) }
  FWeapon.WorldHolder.Exists := FWeapon.Holder.Exists and not PlayerDead;
  FWeapon.World.Shown := FWeapon.WorldHolder.Exists;
  if not FWeapon.WorldHolder.Exists then
    Exit;
  { at the joint (idEntity::BindToJoint), in the body's model space }
  if not FPlayerModel.JointTransform(FWeapon.AttachJoint, M) then
    M := TMatrix4.Identity;
  MatrixDecompose(TranslationMatrix(FPlayerModel.Scene.Translation) * M, T, R, Scale);
  FWeapon.WorldHolder.Translation := T;
  FWeapon.WorldHolder.Rotation := R;
  { its flash surfaces, and in third person the flash light at its "flash"
    joint (idWeapon's worldMuzzleFlash, flashJointWorld), forward along
    the gun }
  UpdateFlashSurfaces(FWeapon, FWeapon.World);
  if ThirdPersonActive and (FWeapon.FlashRadius > 0) and
     (FTime < FWeapon.FlashStart + FWeapon.FlashTime) then
  begin
    Fwd := FWeapon.World.Scene.LocalToWorldDirection(D3ToCge(Vector3(1, 0, 0))).Normalize;
    FMuzzleFlashPos := FlashPosition(FWeapon.World, Fwd, FWeapon.WorldHolder.WorldTranslation);
    if FWorldFlashLogged <> FWeapon.FlashStart then
    begin
      FWorldFlashLogged := FWeapon.FlashStart;
      WritelnLog('Doom3World', 'Muzzle flash of %s''s world model at %s', [FWeapon.DefName,
        CgeToD3(FMuzzleFlashPos).ToString]);
    end;
  end;
end;

function TD3Game.ThirdPersonActive: Boolean;
begin
  Result := ThirdPerson or (PlayerDead and ThirdPersonDeath);
end;

procedure TD3Game.PlayerTeleported(const Eye: TVector3);
begin
  { the eye the next update reads (FPlayerEye is the last update's) }
  FPrevEye := Eye - Vector3(0, FEyeHeight, 0);
  FHasPrevEye := True;
  FFalling := False;
  { a jump, not a move through what lies between }
  FTriggerFeetSet := False;
end;

function TD3Game.PlayerFeet: TVector3;
begin
  Result := FPlayerEye - Vector3(0, FEyeHeight, 0);
end;

function TD3Game.PlayerBodyHeight: Single;
begin
  if PlayerDead then
    Result := 20
  else
  if FCrouched then
    Result := 38
  else
    Result := 74;
end;

function TD3Game.CrouchSpeedScale: Single;
begin
  if FCrouched and not PlayerDead then
    Result := 80 / 140
  else
    Result := 1;
end;

function TD3Game.CanStandUp(const Eye: TVector3): Boolean;
const
  { the box's corners, a little inside (the walls touch its sides) }
  Corners: array [0..4] of TVector2 = ((X: 0; Y: 0), (X: -14; Y: -14), (X: 14; Y: -14),
    (X: -14; Y: 14), (X: 14; Y: 14));
var
  Feet, A: TVector3;
  I: Integer;
begin
  { idPhysics_Player::CheckDuck: a trace up from the crouched box to the
    standing height }
  Result := True;
  if (FMap = nil) or (FMap.World = nil) then
    Exit;
  Feet := Eye - Vector3(0, FEyeHeight, 0);
  if PlayerByPhysics then
    Exit(FPlayerPhysics.RoomFor(CgeToD3(Feet), 38, 74));
  for I := Low(Corners) to High(Corners) do
  begin
    A := Feet + Vector3(Corners[I].X, 37, Corners[I].Y);
    if FMap.World.WorldSegmentCollision(A, A + Vector3(0, 74 - 37, 0)) then
      Exit(False);
  end;
end;

procedure TD3Game.UpdateCrouch(const SecondsPassed: Single; const Eye: TVector3);
const
  { pm_normalviewheight, pm_crouchviewheight, pm_deadviewheight,
    pm_crouchrate }
  NormalViewHeight = 68;
  CrouchViewHeight = 32;
  DeadViewHeight = 10;
  CrouchRate = 0.87;
var
  Target: Single;
  WasCrouched: Boolean;
begin
  WasCrouched := FCrouched;
  if PlayerDead then
    Target := DeadViewHeight
  else
  begin
    if PlayerCrouchHeld and not PlayerFlying then
      FCrouched := True
    else
    if FCrouched and (PlayerFlying or CanStandUp(Eye)) then
      FCrouched := False;
    if FCrouched then
      Target := CrouchViewHeight
    else
      Target := NormalViewHeight;
  end;
  if FCrouched <> WasCrouched then
    WritelnLog('Doom3World', 'Player %s', [BoolToStr(FCrouched, 'crouches', 'stands up')]);
  if (FEyeHeight <> Target) and (SecondsPassed > 0) then
  begin
    FEyeHeight := Target + (FEyeHeight - Target) * Power(CrouchRate, SecondsPassed * 60);
    if Abs(FEyeHeight - Target) < 0.05 then
      FEyeHeight := Target;
  end;
end;

procedure TD3Game.ThirdPersonView(const Eye: TVector3; var Angles: TVector3; out ViewPos: TVector3);
const
  { RAGDOLL_DEATH_TIME }
  DeathTime = 3;
begin
  if ThirdPerson then
    ThirdPersonViewAt(Eye, Angles, ThirdPersonAngle, ThirdPersonRange, ThirdPersonHeight,
      ThirdPersonClip, ViewPos)
  else
    ThirdPersonViewAt(Eye, Angles, 0, 20 + 120 * Min(1, FDeadTime / DeathTime), 0, False, ViewPos);
end;

procedure TD3Game.ThirdPersonViewAt(const Eye: TVector3; var Angles: TVector3; const AAngle, ARange,
  AHeight: Single; const AClip: Boolean; out ViewPos: TVector3);
const
  { THIRD_PERSON_FOCUS_DISTANCE, the clip box's half size }
  FocusDistance = 512;
  ClipSize = 4;
var
  Origin, Focus, View, Fwd, Right, Dir: TVector3;
  SideScale, ForwardScale, Fraction, FocusDist: Single;
  M: TMatrix3;
  A: TVector3;

  { the trace from Origin to View: how far it gets (0..1) }
  function Trace(const ToPos: TVector3): Single;
  var
    D: TVector3;
    L, HitDist: Single;
  begin
    Result := 1;
    D := D3ToCge(ToPos - Origin);
    L := D.Length;
    if L < 0.01 then
      Exit;
    if (FMap.World.WorldRayCast(D3ToCge(Origin), D / L, HitDist) <> nil) and
       (HitDist < L + ClipSize) then
      Result := Max(0, (HitDist - ClipSize) / L);
  end;

begin
  Origin := CgeToD3(Eye);
  A := Angles;
  if AAngle <> 0 then
    A.X := 0;
  { not too far overhead }
  A.X := Min(A.X, 45);
  Focus := Origin + D3Forward(A.X, A.Y) * FocusDistance;
  Focus.Z := Focus.Z + AHeight;
  View := Origin;
  View.Z := View.Z + 8 + AHeight;
  A.X := A.X * 0.5;
  M := AnglesMatrix(A);
  Fwd := Vector3(M.Data[0, 0], M.Data[0, 1], M.Data[0, 2]);
  Right := Vector3(M.Data[1, 0], M.Data[1, 1], M.Data[1, 2]);
  SinCos(DegToRad(AAngle), SideScale, ForwardScale);
  View := View - Fwd * (ARange * ForwardScale) + Right * (ARange * SideScale);
  if AClip and (FMap <> nil) and (FMap.World <> nil) then
  begin
    { not in a wall; a low ceiling lifts it, then once more }
    Fraction := Trace(View);
    if Fraction < 1 then
    begin
      View := Origin + (View - Origin) * Fraction;
      View.Z := View.Z + (1 - Fraction) * 32;
      Fraction := Trace(View);
      View := Origin + (View - Origin) * Fraction;
    end;
  end;
  { look at the focus point }
  Dir := Focus - View;
  FocusDist := Max(1, Sqrt(Sqr(Dir.X) + Sqr(Dir.Y)));
  A.X := -RadToDeg(ArcTan2(Dir.Z, FocusDist));
  A.Y := A.Y - AAngle;
  Angles := A;
  ViewPos := D3ToCge(View);
end;

procedure TD3Game.UpdateWeaponView(const SecondsPassed: Single);
begin
  if (FWeapon = nil) or (FWeapon.View = nil) then
    Exit;
  PresentWeapon(FWeapon);
  { no view model in third person (idPlayer: pm_thirdPerson hides it)
    or without ui_showGun (idWeapon::PresentWeapon: the flash's light
    and the brass go on) }
  FWeapon.Holder.Visible := ShowGun and not ThirdPerson;
  FWeapon.View.Shown := FWeapon.Holder.Exists and ShowGun and not ThirdPerson;
  FWeapon.View.Update(SecondsPassed);
end;

constructor TD3Actor.Create;
var
  C: Integer;
begin
  inherited Create;
  for C := Low(Channels) to High(Channels) do
    Channels[C] := TD3ActorChannel.Create;
end;

destructor TD3Actor.Destroy;
var
  C: Integer;
begin
  for C := Low(Channels) to High(Channels) do
    Channels[C].Free;
  Obj.Free;
  inherited Destroy;
end;

procedure TD3Actor.SetFlag(const AName: String; const Value: Single);
var
  I: Integer;
begin
  if Obj.Typ.FindField(AName, I) then
    Obj.Fields[I] := D3FloatValue(Value);
end;

{ Is a "key=value" line of an entity's Pairs one of its targets (key
  "target..."), without making the key's string (TStrings.Names): the
  AI scripts look through a monster's keys for combat nodes every frame. }
function IsTargetPair(const Line: String): Boolean;
begin
  Result := (Length(Line) >= 6) and (StrLIComp(PChar(Line), 'target', 6) = 0);
end;

function TD3Game.ScriptEntityObject(const Handle: Integer): TD3ScriptObject;
var
  A: TD3Actor;
begin
  if Handle = WeaponHandle then
  begin
    if FWeapon <> nil then
      Result := FWeapon.Obj
    else
      Result := nil;
    Exit;
  end;
  A := FindActor(Handle);
  if A <> nil then
    Result := A.Obj
  else
    Result := nil;
end;

function TD3Game.FindActor(const Handle: Integer): TD3Actor;
begin
  if Handle <= 0 then
    Exit(nil);
  if not FActorByHandle.TryGetValue(Handle, Result) then
    Result := nil;
end;

function TD3Game.SpawnActor(const ME: TD3ModelEntity): TD3Actor;
var
  E: TD3MapEntity;
  T, Character: TD3ScriptType;
  A: TD3Actor;
  C, MonsterCount, I, J: Integer;
  LookScale: TVector3;
  IsMonster, Supported: Boolean;
  SName: String;
  Mon, M: TD3Monster;
begin
  Result := nil;
  if FScript = nil then
    Exit;
  Character := FScript.FindType('character');
  MonsterCount := 0;
  E := ME.Entity;
  { characters, and monsters whose script object is supported; cinematic
    characters just play their anim (Activate) }
  { an idAI with "cinematic" 1 runs its script like any other (idAI only
    skips it for num_cinematics); CD3_CINEMATIC_SCRIPTS=0: it only plays
    its anim when activated (Activate) }
  if (E.Value('spawnclass') <> 'idAI') or D3CinematicAI(E) or
     (E.BoolValue('cinematic') and not CinematicScripts) then
    Exit;
  T := FScript.FindType(E.Value('scriptobject'));
  if T = nil then
    Exit;
  IsMonster := D3IsMonster(E);
  if IsMonster then
  begin
    Supported := False;
    for SName in ScriptedMonsterObjects do
      if (FScript.FindType(SName) <> nil) and T.IsA(FScript.FindType(SName)) then
        Supported := True;
    if not Supported then
      Exit;
  end else
  { characters, and the other AI objects that aren't monsters
    (ai_character_prone: cpu's wounded Campbell) }
  if ((Character = nil) or not T.IsA(Character)) and
     ((FScript.FindType('ai') = nil) or not T.IsA(FScript.FindType('ai')) or
      ((FScript.FindType('monster_base') <> nil) and T.IsA(FScript.FindType('monster_base')))) then
    Exit;
  A := TD3Actor.Create;
  A.Model := ME;
  A.Handle := EntityHandle(E);
  A.Obj := TD3ScriptObject.Create(T);
  A.Thinking := True;
  A.MeleeRange := E.FloatValue('melee_range', 64);
  { idAI::Spawn's flying settings (it reads fly_bob_vert into the
    horizontal bob and fly_bob_horz into the vertical one) }
  A.MoveType := MoveTypeAnim;
  A.FlySpeed := E.FloatValue('fly_speed', 100);
  A.FlyOffset := E.FloatValue('fly_offset', 0);
  A.FlyBobStrength := E.FloatValue('fly_bob_strength', 50);
  A.FlyBobHorz := E.FloatValue('fly_bob_vert', 2);
  A.FlyBobVert := E.FloatValue('fly_bob_horz', 2.7);
  A.FlySeekScale := E.FloatValue('fly_seek_scale', 4);
  A.FlyRollScale := E.FloatValue('fly_roll_scale', 90);
  A.FlyRollMax := E.FloatValue('fly_roll_max', 60);
  A.FlyPitchScale := E.FloatValue('fly_pitch_scale', 45);
  A.FlyPitchMax := E.FloatValue('fly_pitch_max', 30);
  { look_joint <joint> = pitch yaw roll shares of the look angles }
  for I := 0 to E.Pairs.Count - 1 do
    if SameText(Copy(E.Pairs.Names[I], 1, 11), 'look_joint ') then
    begin
      J := ME.Instance.Model.JointIndex(Trim(Copy(E.Pairs.Names[I], 12, MaxInt)));
      if J < 0 then
        Continue;
      LookScale := ParseVector3(E.Pairs.ValueFromIndex[I], TVector3.Zero);
      SetLength(A.LookJoints, Length(A.LookJoints) + 1);
      A.LookJoints[High(A.LookJoints)].Joint := J;
      A.LookJoints[High(A.LookJoints)].Scale := Vector2(LookScale.X, LookScale.Y);
    end;
  LookScale := ParseVector3(E.Value('look_min'), Vector3(-80, -180, 0));
  A.LookMin := Vector2(LookScale.X, LookScale.Y);
  LookScale := ParseVector3(E.Value('look_max'), Vector3(80, 180, 0));
  A.LookMax := Vector2(LookScale.X, LookScale.Y);
  A.HeadFocusRate := E.FloatValue('head_focus_rate', 0.1);
  ME.Instance.OnFrameCommand := @ActorFrameCommand;
  if ME.HeadInstance <> nil then
    ME.HeadInstance.OnFrameCommand := @ActorFrameCommand;
  { idAnimator's torso channel, for torso actions while the legs walk }
  if TorsoChannels and (ME.TorsoChannel <> '') then
    ME.Instance.SetTorsoChannel(ME.TorsoChannel);
  if IsMonster then
  begin
    { health and shots: the game's monster, its simple AI off }
    Mon := nil;
    for M in FMonsters do
      if M.Model = ME then
        Mon := M;
    if Mon = nil then
      Mon := SpawnMonster(ME);
    Mon.Actor := A;
    Mon.Dormant := False;
    A.Monster := Mon;
    Inc(MonsterCount);
  end;
  A.Yaw := E.Angle;
  A.IdealYaw := A.Yaw;
  A.TurnRate := E.FloatValue('turn_rate', 360);
  A.Main := FScript.NewPersistentThread(E.Name + ' state');
  A.Main.Tag := A.Handle;
  for C := Low(A.Channels) to High(A.Channels) do
  begin
    A.Channels[C].Thread := FScript.NewPersistentThread(E.Name + ' anim ' + IntToStr(C));
    A.Channels[C].Thread.Tag := A.Handle;
    A.Channels[C].Thread.Channel := C;
  end;
  { idActor::ConstructScriptObject: the object's init in the main thread }
  FScript.RestartThread(A.Main, T.FindMethodToRun('init'), A.Handle);
  FActors.Add(A);
  { the first actor of a handle, like the list's search }
  if not FActorByHandle.ContainsKey(A.Handle) then
    FActorByHandle.Add(A.Handle, A);
  Result := A;
end;

procedure TD3Game.SpawnActors;
var
  ME: TD3ModelEntity;
  Owners: TList;
  P: Pointer;
  Attached: Integer;
  A: TD3Actor;
  MonsterCount: Integer;
  Mon: TD3Monster;
  Plain: TStringList;
begin
  if FScript = nil then
    Exit;
  MonsterCount := 0;
  for ME in FMap.Models do
  begin
    A := SpawnActor(ME);
    if (A <> nil) and (A.Monster <> nil) then
      Inc(MonsterCount);
  end;
  { their def_attach props (idActor::SetupAttachments: every idActor, AI
    or not); the models first, the list grows }
  Owners := TList.Create;
  try
    for ME in FMap.Models do
      if (ME.Entity.Value('spawnclass') = 'idAI') or (ME.Entity.Value('spawnclass') = 'idActor') then
        Owners.Add(ME);
    Attached := 0;
    for P in Owners do
      Inc(Attached, SpawnAttachments(TD3ModelEntity(P)));
    if Attached > 0 then
      WritelnLog('Doom3World', 'Attachments (def_attach): %d props on the actors'' joints', [Attached]);
  finally
    Owners.Free;
  end;
  if FActors.Count > 0 then
    WritelnLog('Doom3World', 'Actors: %d run their AI scripts (%d monsters)', [FActors.Count, MonsterCount]);
  { monsters left with the built-in behavior (walk to the player, hit):
    their script object is not in ScriptedMonsterObjects }
  Plain := TStringList.Create;
  try
    Plain.Sorted := True;
    Plain.Duplicates := dupIgnore;
    for Mon in FMonsters do
      if (Mon.Actor = nil) and (Mon.Model <> nil) and (Mon.Model.Entity.Value('spawnclass') = 'idAI') and
         not Mon.Model.Entity.BoolValue('cinematic') then
        Plain.Add(Mon.Model.Entity.ClassName_ + ' (' + Mon.Model.Entity.Value('scriptobject') + ')');
    if Plain.Count > 0 then
    begin
      Plain.Delimiter := ',';
      Plain.StrictDelimiter := True;
      WritelnLog('Doom3World', 'Monsters without their AI script (built-in behavior): %s',
        [StringReplace(Plain.DelimitedText, ',', ', ', [rfReplaceAll])]);
    end;
  finally
    Plain.Free;
  end;
end;

function TD3Game.ActorChannel(const A: TD3Actor; const Channel: Single): TD3ActorChannel;
var
  C: Integer;
begin
  { ANIMCHANNEL_ALL = 0 plays on the body: the legs channel here }
  C := Round(Channel);
  if (C < Low(A.Channels)) or (C > High(A.Channels)) then
    C := 2;
  Result := A.Channels[C];
end;

function TD3Game.ActorAnim(const A: TD3Actor; const Channel: Single; const AnimName: String; const Loop: Boolean): Boolean;
var
  C: TD3ActorChannel;
  Instance: TD3Md5Instance;
begin
  Result := True;
  C := ActorChannel(A, Channel);
  { the head channel plays on the head model, the others on the body }
  if Round(Channel) = 3 then
    Instance := A.Model.HeadInstance
  else
    Instance := A.Model.Instance;
  { a missing anim leaves the channel playing what it played ("missing
    '' animation": monster_base's playCustomCycle of an empty "anim" key
    keeps Torso_Idle's idle; monorail's commando 19 stood in its bind
    pose; env CD3_MISSING_ANIM_KEEPS=0 clears the channel as before) }
  if (Instance <> nil) and MissingAnimKeeps and
     ((AnimName = '') or (Instance.ResolveAnim(AnimName) = '')) then
  begin
    C.BlendFrames := 0;
    Exit(False);
  end;
  C.AnimStart := FTime;
  C.AnimLoop := Loop;
  C.AnimLength := 0;
  C.AnimName := '';
  C.AnimBlend := C.BlendFrames;
  C.BlendFrames := 0;
  if Instance = nil then
    Exit;
  { name1, name2... chosen now, so its length is the one played }
  C.AnimName := Instance.ResolveAnim(AnimName);
  C.AnimLength := Instance.AnimDurationOf(C.AnimName);
  { the head plays its channel at once; the body's anim is chosen in
    UpdateActors from the torso and legs channels }
  if Round(Channel) = 3 then
    Instance.PlayAnim(C.AnimName, Loop, C.AnimBlend / 24);
end;

procedure TD3Game.EnableActorChannel(const A: TD3Actor; const C: TD3ActorChannel);
begin
  { idAnimState::Enable: an overridden channel runs its state again, from
    its start }
  if not C.Disabled then
    Exit;
  C.Disabled := False;
  if C.StateName <> '' then
  begin
    C.PendingFunction := A.Obj.Typ.FindMethodToRun(C.StateName);
    C.PendingName := C.StateName;
    C.HasPending := C.PendingFunction <> nil;
  end;
end;

function TD3Game.ActorEvent(const A: TD3Actor; const Thread: TD3ScriptThread; const N: String;
  const Args: TD3ValueArray; var EventResult: TD3Value): Boolean;
var
  Hearer: Integer;
  C, Other2: TD3ActorChannel;
  F: TD3ScriptFunction;
  Other: TD3MapEntity;
  D: Single;
  Pos: TVector3;
  S: String;
  DamageDef: TStringList;
  I: Integer;
  Targets: array of Integer;
  Ignored: Integer;
  Node: TD3CombatNode;
  Mov, Kicked: TD3Moveable;
  Eye, Other3, Dir: TVector3;
  J: Integer;

  function ArgF(const Index: Integer): Single;
  begin
    Result := D3ValueToFloat(Args[Index]);
  end;

  function NormalizeYaw(const Y: Single): Single;
  begin
    Result := Y - 360 * Floor((Y + 180) / 360);
  end;

  procedure MoveTo(const P: TVector3);
  begin
    A.Goal := P;
    A.Moving := True;
    A.ChaseEnemy := False;
    A.MoveDirect := False;
    { the script sees the move started at once (idAI::MoveToPosition) }
    A.SetFlag('AI_MOVE_DONE', 0);
    A.SetFlag('AI_FORWARD', 1);
  end;

  procedure MoveDone;
  begin
    A.Moving := False;
    A.ChaseEnemy := False;
    A.MoveDirect := False;
    A.SetFlag('AI_MOVE_DONE', 1);
    A.SetFlag('AI_FORWARD', 0);
  end;

begin
  Result := True;
  case N of
    'setState', 'setNextState':
      begin
        { the main thread switches to the state function next frame
          (idActor::SetState; setState stops the current one now) }
        F := A.Obj.Typ.FindMethodToRun(D3ValueToString(Args[0]));
        A.IdealFunction := F;
        A.IdealName := D3ValueToString(Args[0]);
        A.HasIdeal := True;
        if (N = 'setState') and (Thread = A.Main) then
        begin
          Thread.Yield;
          FStateSwitch := A;
        end;
      end;
    'getState': EventResult := D3StringValue(A.StateName);
    'animState':
      begin
        C := ActorChannel(A, ArgF(0));
        C.PendingFunction := A.Obj.Typ.FindMethodToRun(D3ValueToString(Args[1]));
        C.PendingName := D3ValueToString(Args[1]);
        C.HasPending := True;
        C.Disabled := False;
        { idActor::SetAnimState: the torso's state enables the legs' and
          the other way round }
        if OverrideAnims and ((Round(ArgF(0)) = 1) or (Round(ArgF(0)) = 2)) then
          EnableActorChannel(A, ActorChannel(A, 3 - Round(ArgF(0))));
        { idActor::SetAnimState: the new state's first anim blends in }
        if Length(Args) > 2 then
          C.BlendFrames := ArgF(2);
        if Thread = C.Thread then
          Thread.Yield;
      end;
    'inAnimState':
      begin
        C := ActorChannel(A, ArgF(0));
        if C.HasPending then
          EventResult := D3FloatValue(Ord(SameText(C.PendingName, D3ValueToString(Args[1]))))
        else
          EventResult := D3FloatValue(Ord(SameText(C.StateName, D3ValueToString(Args[1]))));
      end;
    'playAnim':
      begin
        if ActorAnim(A, ArgF(0), D3ValueToString(Args[1]), False) then
        begin
          ActorChannel(A, ArgF(0)).Idle := False;
          EventResult := D3FloatValue(1);
        end else
          EventResult := D3FloatValue(0);
      end;
    'playCycle', 'idleAnim':
      begin
        if ActorAnim(A, ArgF(0), D3ValueToString(Args[1]), True) then
        begin
          ActorChannel(A, ArgF(0)).Idle := N = 'idleAnim';
          EventResult := D3FloatValue(1);
        end else
          EventResult := D3FloatValue(0);
      end;
    'animDone':
      begin
        { a played animation (not a cycle) at its end, minus the blend
          frames (24 per second) }
        C := ActorChannel(A, ArgF(0));
        D := C.AnimLength - ArgF(1) / 24;
        { the body starts the channel's anim in UpdateActors, up to a frame
          after the script did: wait for the model's own time too, or the
          anim's last move (AnimMove) would be lost }
        S := C.AnimName + ':' + FloatToStr(C.AnimStart);
        EventResult := D3FloatValue(Ord(not C.AnimLoop and (FTime - C.AnimStart >= D) and
          ((Round(ArgF(0)) = 3) or (A.Model.Instance = nil) or A.Model.Instance.Paused or
           ((A.TorsoKey = S) and (A.Model.Instance.TorsoTime >= D)) or
           ((A.TorsoKey <> S) and ((A.BodyKey <> S) or (A.Model.Instance.AnimTime >= D))))));
      end;
    'stopAnim': ActorChannel(A, ArgF(0)).AnimName := '';
    'hasAnim':
      if Round(ArgF(0)) = 3 then
        EventResult := D3FloatValue(Ord((A.Model.HeadInstance <> nil) and
          A.Model.HeadInstance.HasAnim(D3ValueToString(Args[1]))))
      else
        EventResult := D3FloatValue(Ord(A.Model.Instance.HasAnim(D3ValueToString(Args[1]))));
    'chooseAnim':
      if A.Model.Instance.HasAnim(D3ValueToString(Args[1])) then
        EventResult := D3StringValue(D3ValueToString(Args[1]));
    'waitAction':
      begin
        A.WaitAction := D3ValueToString(Args[0]);
        Thread.WaitFor(A.Handle);
      end;
    'finishAction':
      if SameText(A.WaitAction, D3ValueToString(Args[0])) then
        A.WaitAction := '';
    'getEnemy':
      if A.HasEnemy then
        EventResult := D3EntityValue(PlayerHandle)
      else
        EventResult := D3EntityValue(0);
    'setEnemy', 'locateEnemy':
      { the player is the only enemy there is }
      if not NoTarget and not PlayerDead then
        A.HasEnemy := True;
    'clearEnemy':
      begin
        A.HasEnemy := False;
        A.ChaseEnemy := False;
      end;
    'checkForEnemy', 'findEnemy':
      if ActorCanSeePlayer(A, (N = 'checkForEnemy') and (ArgF(0) <> 0)) then
      begin
        A.HasEnemy := True;
        EventResult := D3EntityValue(PlayerHandle);
      end;
    'faceEnemy':
      if A.HasEnemy then
      begin
        Pos := CgeToD3(FPlayerEye) - CgeToD3(A.Model.Holder.Translation);
        if Sqr(Pos.X) + Sqr(Pos.Y) > 0.01 then
          A.IdealYaw := RadToDeg(ArcTan2(Pos.Y, Pos.X));
      end;
    'moveToEnemy':
      if A.HasEnemy then
      begin
        Pos := CgeToD3(FPlayerEye) - CgeToD3(A.Model.Holder.Translation);
        if Sqrt(Sqr(Pos.X) + Sqr(Pos.Y)) <= A.MeleeRange then
          { already there }
          MoveDone
        else
        begin
          A.ChaseEnemy := True;
          A.Moving := True;
          A.MoveDirect := False;
          A.SetFlag('AI_MOVE_DONE', 0);
          A.SetFlag('AI_FORWARD', 1);
        end;
      end else
        MoveDone;
    'enemyRange', 'enemyRange2D':
      begin
        Pos := CgeToD3(FPlayerEye) - CgeToD3(A.Model.Holder.Translation);
        if N = 'enemyRange2D' then
          Pos.Z := 0;
        EventResult := D3FloatValue(Pos.Length);
      end;
    'enemyPosition': EventResult := D3VectorValue(CgeToD3(PlayerFeet));
    'testMeleeAttack', 'canHitEnemy':
      begin
        Pos := CgeToD3(FPlayerEye) - CgeToD3(A.Model.Holder.Translation);
        D := Sqrt(Sqr(Pos.X) + Sqr(Pos.Y));
        if N = 'testMeleeAttack' then
          EventResult := D3FloatValue(Ord(A.HasEnemy and not PlayerDead and
            (D <= A.MeleeRange + PlayerRadius)))
        else
          EventResult := D3FloatValue(Ord(A.HasEnemy and ActorCanSeePlayer(A, False)));
      end;
    'canReachEnemy', 'canSee': EventResult := D3FloatValue(1);
    'canHitEnemyFromAnim':
      EventResult := D3FloatValue(Ord(A.HasEnemy and ActorCanSeePlayer(A, False)));
    'entityInAttackCone':
      begin
        { within attack_cone degrees of its facing }
        Pos := CgeToD3(FPlayerEye) - CgeToD3(A.Model.Holder.Translation);
        D := RadToDeg(ArcTan2(Pos.Y, Pos.X)) - A.Yaw;
        D := D - 360 * Floor((D + 180) / 360);
        EventResult := D3FloatValue(Ord((Args[0].E = PlayerHandle) and
          (Abs(D) <= A.Model.Entity.FloatValue('attack_cone', 70) / 2)));
      end;
    'predictEnemyPos': EventResult := D3VectorValue(CgeToD3(PlayerFeet));
    'animLength':
      EventResult := D3FloatValue(A.Model.Instance.AnimDurationOf(
        A.Model.Instance.ResolveAnim(D3ValueToString(Args[1]))));
    { Resurrection of Evil's idActor::Event_AnimDistance: how far the
      anim's root moves in all (the berserk hunter's charges) }
    'animDistance':
      if A.Model.Instance.HasAnim(D3ValueToString(Args[1])) then
        EventResult := D3FloatValue(A.Model.Instance.AnimMovementDelta(
          A.Model.Instance.ResolveAnim(D3ValueToString(Args[1]))).Length)
      else
        EventResult := D3FloatValue(0);
    { no dodging, leaping, combat nodes or touching yet }
    'touches': EventResult := D3FloatValue(0);
    'getClosestHiddenTarget': EventResult := D3EntityValue(0);
    { dodges: room for an anim's movement (evade_left...), turned to the
      ideal yaw, or towards the enemy }
    'testAnimMove':
      EventResult := D3FloatValue(Ord(AnimMoveClear(A, D3ValueToString(Args[0]), A.IdealYaw)));
    'testAnimMoveTowardEnemy':
      if A.HasEnemy then
      begin
        Pos := CgeToD3(FPlayerEye) - CgeToD3(A.Model.Holder.Translation);
        EventResult := D3FloatValue(Ord(AnimMoveClear(A, D3ValueToString(Args[0]),
          RadToDeg(ArcTan2(Pos.Y, Pos.X)))));
      end else
        EventResult := D3FloatValue(0);
    { combat nodes (idCombatNode) among its targets }
    'getCombatNode':
      begin
        { the closest one closer than the enemy, with the enemy in its cone }
        EventResult := D3EntityValue(0);
        if A.HasEnemy and not PlayerDead then
        begin
          Pos := CgeToD3(A.Model.Holder.Translation);
          D := (Pos - CgeToD3(PlayerFeet)).Length;
          for I := 0 to A.Model.Entity.Pairs.Count - 1 do
            if IsTargetPair(A.Model.Entity.Pairs[I]) then
            begin
              Node := CombatNodeOf(FindEntity(A.Model.Entity.Pairs.ValueFromIndex[I]));
              if (Node <> nil) and not Node.Disabled and
                 Node.PlayerInView(CgeToD3(PlayerFeet)) and
                 ((Pos - Node.Entity.Origin).Length < D) then
              begin
                D := (Pos - Node.Entity.Origin).Length;
                EventResult := D3EntityValue(EntityHandle(Node.Entity));
              end;
            end;
        end;
      end;
    'findEnemyInCombatNodes':
      begin
        EventResult := D3EntityValue(0);
        if not PlayerHiddenFromAI and not PlayerDead then
          for I := 0 to A.Model.Entity.Pairs.Count - 1 do
            if IsTargetPair(A.Model.Entity.Pairs[I]) then
            begin
              Node := CombatNodeOf(FindEntity(A.Model.Entity.Pairs.ValueFromIndex[I]));
              if (Node <> nil) and not Node.Disabled and
                 Node.PlayerInView(CgeToD3(PlayerFeet)) then
              begin
                EventResult := D3EntityValue(PlayerHandle);
                Break;
              end;
            end;
      end;
    'enemyInCombatCone':
      begin
        Node := CombatNodeOf(HandleEntity(Args[0].E));
        EventResult := D3FloatValue(Ord(A.HasEnemy and not PlayerDead and (Node <> nil) and
          Node.PlayerInView(CgeToD3(PlayerFeet))));
      end;
    'getJumpVelocity': EventResult := D3VectorValue(TVector3.Zero);
    'setLinearVelocity':
      ;
    'getPainAnim':
      if (A.Monster <> nil) and (A.Monster.PainAnimName <> '') then
        EventResult := D3StringValue(A.Monster.PainAnimName)
      else
        EventResult := D3StringValue('pain');
    'stopThinking':
      begin
        A.Thinking := False;
        A.Moving := False;
        Thread.Yield;
      end;
    'getHealth':
      if A.Monster <> nil then
        EventResult := D3FloatValue(A.Monster.Health);
    'getHead':
      { its head is no entity here: the actor stands for it (the head
        channel plays on the head model) }
      if A.Model.HeadInstance <> nil then
        EventResult := D3EntityValue(A.Handle)
      else
        EventResult := D3EntityValue(0);
    'setTalkState': A.TalkState := Round(ArgF(0));
    'setDamageGroupScale', 'setDamageGroupScaleAll':
      { idActor::Event_SetDamageGroupScale(All): the joints' damage scales
        (erebus6's hunter is shielded, then hurt only in its "body") }
      if A.Monster <> nil then
      begin
        if not A.Monster.ZonesBuilt then
          BuildDamageZones(A.Monster);
        for I := 0 to High(A.Monster.JointScales) do
          if N = 'setDamageGroupScaleAll' then
            A.Monster.JointScales[I] := ArgF(0)
          else
          if SameText(A.Monster.JointZones[I], Args[0].S) then
            A.Monster.JointScales[I] := ArgF(1);
        if N = 'setDamageGroupScaleAll' then
          WritelnLog('Doom3World', '%s: damage scale %.2f everywhere', [A.Model.Entity.Name, ArgF(0)])
        else
          WritelnLog('Doom3World', '%s: damage scale %.2f in %s', [A.Model.Entity.Name, ArgF(1), Args[0].S]);
      end;
    'getDamageGroupScale':
      { idActor::Event_GetDamageGroupScale: the first joint of the group, 0
        without one }
      begin
        EventResult := D3FloatValue(0);
        if A.Monster <> nil then
        begin
          if not A.Monster.ZonesBuilt then
            BuildDamageZones(A.Monster);
          for I := 0 to High(A.Monster.JointScales) do
            if SameText(A.Monster.JointZones[I], Args[0].S) then
            begin
              EventResult := D3FloatValue(A.Monster.JointScales[I]);
              Break;
            end;
        end;
      end;
    'avoidObstacles':
      { idAI::Event_AvoidObstacles: 1 steers around them again }
      if A.Monster <> nil then
      begin
        A.Monster.IgnoreObstaclesRead := True;
        A.Monster.IgnoreObstacles := Round(ArgF(0)) <> 1;
      end;
    'setWaitState':
      { idActor's waitState is the action waitAction waits for }
      A.WaitAction := D3ValueToString(Args[0]);
    'getWaitState':
      EventResult := D3StringValue(A.WaitAction);
    'startEmitter':
      begin
        { idAI::StartEmitter(name, joint, particle): a func_emitter bound
          to the joint, made once per name }
        StartActorEmitter(A.Model, Args[0].S, Args[1].S, Args[2].S);
        EventResult := D3EntityValue(0);
      end;
    'stopEmitter':
      StopActorEmitter(A.Model, Args[0].S);
    'setSkin':
      { idEntity::Event_SetSkin }
      if A.Model.Instance <> nil then
        A.Model.Instance.SetSkin(Args[0].S);
    'lookAt', 'lookAtEntity':
      begin
        { idAI::Event_LookAtEntity: $null_entity or no time stops looking }
        A.FocusTarget := Args[0].E;
        A.FocusUntil := FTime + ArgF(1);
        if (A.FocusTarget = 0) or (ArgF(1) <= 0) then
          A.FocusUntil := 0;
      end;
    'lookAtEnemy':
      if A.HasEnemy then
      begin
        A.FocusTarget := PlayerHandle;
        A.FocusUntil := FTime + ArgF(0);
      end;
    'setTalkTarget':
      begin
        A.TalkTarget := Args[0].E;
        { the script sees it at once (it tests AI_TALK right after) }
        A.SetFlag('AI_TALK', Ord(A.TalkTarget <> 0));
      end;
    'getTalkTarget': EventResult := D3EntityValue(A.TalkTarget);
    'heardSound':
      { idAI::Event_HeardSound: the actor that made a noise in the last
        frame, within hearing range (2048), when this actor is in the
        player's view set; with ignore_team only an enemy (the player, for
        monsters) }
      begin
        EventResult := D3EntityValue(0);
        Hearer := AlertEntity;
        if (Hearer = PlayerHandle) and ((ArgF(0) = 0) or (A.Monster <> nil)) and
           InPlayerPvs(A.Model.Holder.Translation) and
           (PointsDistanceSqr(A.Model.Holder.Translation, FPlayerEye) < Sqr(2048)) then
        begin
          EventResult := D3EntityValue(Hearer);
          if not A.HeardLogged then
          begin
            A.HeardLogged := True;
            WritelnLog('Doom3World', '%s hears the player', [A.Model.Entity.Name]);
          end;
        end;
      end;
    'getObstacle':
      if (A.Monster <> nil) and (A.Monster.BlockedBy <> nil) then
        EventResult := D3EntityValue(EntityHandle(TD3Moveable(A.Monster.BlockedBy).Brush.Entity))
      else
        EventResult := D3EntityValue(0);
    'closestEnemyToPoint':
      EventResult := D3EntityValue(0);
    { (of what can be in its way, only the player) }
    'canBecomeSolid': EventResult := D3FloatValue(Ord(not BodyInPlayer(A.Model, A.Monster)));
    'becomeSolid', 'becomeNonSolid': A.Model.NonSolid := N = 'becomeNonSolid';
    'getTurnDelta': EventResult := D3FloatValue(NormalizeYaw(A.IdealYaw - A.Yaw));
    'facingIdeal': EventResult := D3FloatValue(Ord(Abs(NormalizeYaw(A.IdealYaw - A.Yaw)) < 1));
    'getCurrentYaw': EventResult := D3FloatValue(A.Yaw);
    'turnTo': A.IdealYaw := ArgF(0);
    'turnToPos':
      begin
        Pos := Args[0].V - CgeToD3(A.Model.Holder.Translation);
        if Sqr(Pos.X) + Sqr(Pos.Y) > 0.01 then
          A.IdealYaw := RadToDeg(ArcTan2(Pos.Y, Pos.X));
      end;
    'turnToEntity', 'faceEntity':
      begin
        Other := HandleEntity(Args[0].E);
        if Args[0].E = PlayerHandle then
          Pos := CgeToD3(FPlayerEye) - CgeToD3(A.Model.Holder.Translation)
        else
        if Other <> nil then
          Pos := Other.Origin - CgeToD3(A.Model.Holder.Translation)
        else
          Pos := TVector3.Zero;
        if Sqr(Pos.X) + Sqr(Pos.Y) > 0.01 then
          A.IdealYaw := RadToDeg(ArcTan2(Pos.Y, Pos.X));
      end;
    'moveToEntity':
      begin
        Other := HandleEntity(Args[0].E);
        if Other <> nil then
          MoveTo(Other.Origin);
      end;
    'moveToPosition': MoveTo(Args[0].V);
    'stopMove', 'moveToCover': MoveDone;
    'moveStatus':
      { MOVE_STATUS_DONE, MOVE_STATUS_MOVING, MOVE_STATUS_BLOCKED_BY_OBJECT
        (6: pressed into a moveable: the scripts kick it). Blocked by a
        monster (8) stays moving: the scripts' wait for a clear path would
        stop it, and AvoidObstacles gets it past (or through) }
      if A.Moving and (A.Monster <> nil) and (A.Monster.BlockedBy <> nil) then
        EventResult := D3FloatValue(6)
      else
        EventResult := D3FloatValue(Ord(A.Moving));
    'kickObstacles':
      { idAI::Event_KickObstacles( kickEnt, force ): that moveable, or
        $null_entity: the one in its way }
      begin
        Kicked := MoveableOf(HandleEntity(Args[0].E));
        if (Kicked = nil) and (A.Monster <> nil) and (A.Monster.BlockedBy <> nil) then
          Kicked := TD3Moveable(A.Monster.BlockedBy);
        if Kicked <> nil then
          KickMoveable(Kicked, CgeToD3(A.Model.Holder.Translation), D3ValueToFloat(Args[1]));
      end;
    'saveMove':
      begin
        A.SavedGoal := A.Goal;
        A.SavedMoving := A.Moving;
      end;
    'restoreMove':
      begin
        A.Goal := A.SavedGoal;
        A.Moving := A.SavedMoving;
      end;
    'getOrigin': EventResult := D3VectorValue(CgeToD3(A.Model.Holder.Translation));
    { idEntity::Event_GetLinearVelocity: a flyer's velocity (the
      guardian's seekers aim ahead of themselves with it) }
    'getLinearVelocity': EventResult := D3VectorValue(A.Velocity);
    'getAngles': EventResult := D3VectorValue(Vector3(0, A.Yaw, 0));
    'setAngles':
      begin
        A.Yaw := Args[0].V.Y;
        A.IdealYaw := A.Yaw;
      end;
    'distanceTo':
      begin
        Other := HandleEntity(Args[0].E);
        if Args[0].E = PlayerHandle then
          EventResult := D3FloatValue((CgeToD3(PlayerFeet) -
            CgeToD3(A.Model.Holder.Translation)).Length)
        else
        if Other <> nil then
        begin
          D := (Other.Origin - CgeToD3(A.Model.Holder.Translation)).Length;
          EventResult := D3FloatValue(D);
        end;
      end;
    { what the game doesn't do (yet): nothing happens }
    'setNeverDormant':
      A.Model.NeverDormant := D3ValueToFloat(Args[0]) <> 0;
    'allowDamage', 'ignoreDamage':
      { idActor::Event_AllowDamage / Event_IgnoreDamage }
      if A.Monster <> nil then
        A.Monster.NoDamage := N = 'ignoreDamage';
    'setDamageCap':
      { Resurrection of Evil's idActor::Event_SetDamageCap: the health a
        hit leaves at least (below 0: none) }
      if A.Monster <> nil then
      begin
        A.Monster.DamageCap := Round(D3ValueToFloat(Args[0]));
        A.Monster.HasDamageCap := A.Monster.DamageCap >= 0;
      end;
    'overrideAnim':
      if OverrideAnims and (Length(Args) > 0) and ((Round(ArgF(0)) = 1) or (Round(ArgF(0)) = 2)) then
      begin
        { idActor::Event_OverrideAnim: the channel's state stops and it
          plays what the other one plays (SyncAnimChannels: nothing when
          that plays nothing; monster_base's playCustomCycle, monorail's
          commando 19 waiting for its trigger without an anim) }
        C := ActorChannel(A, ArgF(0));
        C.Disabled := True;
        { idAnimState::SetState names the state at once: Enable restarts it }
        if C.HasPending then
          C.StateName := C.PendingName;
        C.HasPending := False;
        C.Thread.State := tsDone;
        Other2 := ActorChannel(A, 3 - Round(ArgF(0)));
        if Other2.AnimName <> '' then
        begin
          C.AnimName := Other2.AnimName;
          C.AnimStart := Other2.AnimStart;
          C.AnimLength := Other2.AnimLength;
          C.AnimLoop := Other2.AnimLoop;
          C.AnimBlend := Other2.AnimBlend;
        end;
      end;
    'setBoneMod', 'allowMovement',
    'disablePain', 'enablePain',
    'animTurn',
    'preventPain',
    'checkAnim', 'setAnimPrefix', 'wakeOnFlashlight',
    'setSmokeVisibility', 'markUsed', 'muzzleFlash':
      ;
    { attacks (idAI's events); projectiles are no entities here: the
      missile events return $null_entity }
    'attackMissile':
      LaunchMissile(A, D3ValueToString(Args[0]), True, False, TVector3.Zero, True);
    'createMissile':
      CreateMissile(A, D3ValueToString(Args[0]));
    'launchMissile':
      LaunchMissileFrom(A, Args[0].V, Args[1].V);
    'fireMissileAtTarget':
      begin
        S := D3ValueToString(Args[1]);
        Other := FindEntity(S);
        if SameText(S, 'player1') then
          LaunchMissile(A, D3ValueToString(Args[0]), False, True, FPlayerEye - Vector3(0, 20, 0), False)
        else
        if Other <> nil then
          LaunchMissile(A, D3ValueToString(Args[0]), False, True, D3ToCge(Other.Origin), False)
        else
          LaunchMissile(A, D3ValueToString(Args[0]), False, False, TVector3.Zero, False);
      end;
    'attackMelee':
      EventResult := D3FloatValue(Ord(ActorAttackMelee(A, D3ValueToString(Args[0]))));
    'directDamage':
      if Args[0].E = PlayerHandle then
        ActorDirectDamage(A, D3ValueToString(Args[1]));
    'meleeAttackToJoint':
      begin
        { idAI::Event_MeleeAttackToJoint: a trace from its eyes to the
          joint hits the player }
        Pos := MuzzlePosition(A, D3ValueToString(Args[0]));
        if A.HasEnemy and not PlayerDead and
           (SegmentToPlayerDistance(A.Model.Holder.Translation + Vector3(0, 64, 0), Pos,
              PlayerFeet, FPlayerEye) <= PlayerRadius) then
          ActorDirectDamage(A, D3ValueToString(Args[1]));
      end;
    'radiusDamageFromJoint':
      begin
        DamageDef := Decls.EntityDef(D3ValueToString(Args[1]));
        if DamageDef <> nil then
        begin
          if D3ValueToString(Args[0]) = '' then
            Pos := A.Model.Holder.Translation
          else
            Pos := MuzzlePosition(A, D3ValueToString(Args[0]));
          RadiusDamage(Pos, Pos, StrToIntDef(DamageDef.Values['damage'], 0),
            StrToFloatDef(DamageDef.Values['radius'], 0, DefaultFormatSettings), A.Model.Entity.Name,
            D3ValueToString(Args[1]));
        end;
      end;
    'attackBegin': A.Attack := D3ValueToString(Args[0]);
    'attackEnd': A.Attack := '';
    'chargeAttack':
      if A.HasEnemy then
      begin
        { idAI::Event_ChargeAttack: straight at the player, hurting it once
          on touch }
        A.Attack := D3ValueToString(Args[0]);
        if A.MoveType = MoveTypeFly then
        begin
          { straight at the enemy's eyes plus fly_offset, at fly_speed
            (DirectMoveToPosition: no steering) }
          Pos := CgeToD3(FPlayerEye) + Vector3(0, 0, A.FlyOffset);
          MoveTo(Pos);
          A.MoveDirect := True;
          A.Velocity := (Pos - CgeToD3(A.Model.Holder.Translation)).Normalize * A.FlySpeed;
        end else
          MoveTo(CgeToD3(PlayerFeet));
        Pos := CgeToD3(FPlayerEye) - CgeToD3(A.Model.Holder.Translation);
        if Sqr(Pos.X) + Sqr(Pos.Y) > 0.01 then
          A.IdealYaw := RadToDeg(ArcTan2(Pos.Y, Pos.X));
      end;
    'testChargeAttack':
      { the distance to charge, 0 when it can't (idAI: a clear path) }
      if A.HasEnemy and not PlayerDead and ActorCanSeePlayer(A, False) then
        EventResult := D3FloatValue((CgeToD3(PlayerFeet) -
          CgeToD3(A.Model.Holder.Translation)).Length)
      else
        EventResult := D3FloatValue(0);
    'canHitEnemyFromJoint':
      EventResult := D3FloatValue(Ord(A.HasEnemy and ActorCanSeePlayer(A, False)));
    'setBlendFrames': ActorChannel(A, ArgF(0)).BlendFrames := ArgF(1);
    'getBlendFrames': EventResult := D3FloatValue(ActorChannel(A, ArgF(0)).BlendFrames);
    { movement types and flying (idAI) }
    'setMoveType':
      begin
        A.MoveType := Round(ArgF(0));
        A.Velocity := TVector3.Zero;
        A.MoveDirect := False;
      end;
    'getMoveType': EventResult := D3FloatValue(A.MoveType);
    'setFlySpeed': A.FlySpeed := ArgF(0);
    'setFlyOffset': A.FlyOffset := ArgF(0);
    'clearFlyOffset': A.FlyOffset := A.Model.Entity.FloatValue('fly_offset', 0);
    'moveToEnemyHeight':
      { flying: up or down to the enemy's eyes plus fly_offset, here }
      if (A.MoveType = MoveTypeFly) and A.HasEnemy then
        MoveTo(Vector3(CgeToD3(A.Model.Holder.Translation).X, CgeToD3(A.Model.Holder.Translation).Y,
          CgeToD3(FPlayerEye).Z + A.FlyOffset))
      else
        MoveDone;
    'waitMove':
      if A.Moving then
      begin
        A.WaitMove := True;
        A.WaitAction := '<move>';
        Thread.WaitFor(A.Handle);
      end;
    'slideTo': MoveTo(Args[0].V);
    'wander', 'moveToAttackPosition': MoveDone;
    'moveOutOfRange':
      begin
        { away from the entity until Range away }
        Other := HandleEntity(Args[0].E);
        if Args[0].E = PlayerHandle then
          Pos := CgeToD3(PlayerFeet)
        else
        if Other <> nil then
          Pos := Other.Origin
        else
          Pos := CgeToD3(A.Model.Holder.Translation);
        Pos := CgeToD3(A.Model.Holder.Translation) - Pos;
        Pos.Z := 0;
        D := Pos.Length;
        if (D < ArgF(1)) and (D > 0.01) then
          MoveTo(CgeToD3(A.Model.Holder.Translation) + Pos / D * (ArgF(1) - D))
        else
          MoveDone;
      end;
    'getEnemyPos': EventResult := D3VectorValue(CgeToD3(PlayerFeet));
    'getEnemyEyePos': EventResult := D3VectorValue(CgeToD3(FPlayerEye));
    'enemyPositionValid': EventResult := D3FloatValue(Ord(A.HasEnemy));
    'findEnemyAI', 'closestReachableEnemyOfEntity':
      if not PlayerHiddenFromAI and not PlayerDead and ActorCanSeePlayer(A, False) then
        EventResult := D3EntityValue(PlayerHandle)
      else
        EventResult := D3EntityValue(0);
    'testMoveToPosition', 'canReachPosition', 'canReachEntity': EventResult := D3FloatValue(1);
    'testAnimAttack': EventResult := D3FloatValue(Ord(A.HasEnemy and ActorCanSeePlayer(A, False)));
    'pushPointIntoAAS': EventResult := D3VectorValue(Args[0].V);
    'getReachableEntityPosition':
      if Args[0].E = PlayerHandle then
        EventResult := D3VectorValue(CgeToD3(PlayerFeet))
      else
      if HandleEntity(Args[0].E) <> nil then
        EventResult := D3VectorValue(HandleEntity(Args[0].E).Origin);
    'travelDistanceToPoint':
      EventResult := D3FloatValue((Args[0].V - CgeToD3(A.Model.Holder.Translation)).Length);
    'travelDistanceToEntity', 'travelDistanceBetweenEntities', 'travelDistanceBetweenPoints':
      begin
        { straight distances (no AAS travel times) }
        if N = 'travelDistanceBetweenPoints' then
          D := (Args[1].V - Args[0].V).Length
        else
        begin
          if N = 'travelDistanceToEntity' then
            Pos := CgeToD3(A.Model.Holder.Translation)
          else
          if Args[0].E = PlayerHandle then
            Pos := CgeToD3(PlayerFeet)
          else
          if HandleEntity(Args[0].E) <> nil then
            Pos := HandleEntity(Args[0].E).Origin
          else
            Pos := TVector3.Zero;
          if N = 'travelDistanceToEntity' then
            I := 0
          else
            I := 1;
          if Args[I].E = PlayerHandle then
            D := (CgeToD3(PlayerFeet) - Pos).Length
          else
          if HandleEntity(Args[I].E) <> nil then
            D := (HandleEntity(Args[I].E).Origin - Pos).Length
          else
            D := 0;
        end;
        EventResult := D3FloatValue(D);
      end;
    'getTurnRate': EventResult := D3FloatValue(A.TurnRate);
    'setTurnRate': A.TurnRate := ArgF(0);
    'setHealth':
      if A.Monster <> nil then
        A.Monster.Health := Round(ArgF(0));
    'kill': KillActor(A);
    'findActorsInBounds':
      begin
        { the player, when its feet are in the box (Doom 3 coordinates) }
        Pos := CgeToD3(PlayerFeet);
        if not PlayerDead and (Pos.X >= Args[0].V.X) and (Pos.Y >= Args[0].V.Y) and (Pos.Z >= Args[0].V.Z) and
           (Pos.X <= Args[1].V.X) and (Pos.Y <= Args[1].V.Y) and (Pos.Z <= Args[1].V.Z) then
          EventResult := D3EntityValue(PlayerHandle)
        else
          EventResult := D3EntityValue(0);
      end;
    { Resurrection of Evil's idEntity::Event_RandomTarget: one of its
      targets at random, not the one named (when it has others) }
    'randomTarget':
      begin
        Targets := nil;
        Ignored := 0;
        for I := 0 to A.Model.Entity.Pairs.Count - 1 do
          if IsTargetPair(A.Model.Entity.Pairs[I]) then
          begin
            Other := FindEntity(A.Model.Entity.Pairs.ValueFromIndex[I]);
            if Other = nil then
              Continue;
            if (Ignored = 0) and (D3ValueToString(Args[0]) <> '') and
               SameText(Other.Name, D3ValueToString(Args[0])) then
              Ignored := EntityHandle(Other)
            else
              Targets := Concat(Targets, [EntityHandle(Other)]);
          end;
        { the ignored one only when it is the only target }
        if (Length(Targets) = 0) and (Ignored <> 0) then
          Targets := [Ignored];
        if Length(Targets) > 0 then
          EventResult := D3EntityValue(Targets[Random(Length(Targets))])
        else
          EventResult := D3EntityValue(0);
      end;
    'getRandomTarget':
      begin
        { one of its targets of that class, at random }
        Targets := nil;
        for I := 0 to A.Model.Entity.Pairs.Count - 1 do
          if IsTargetPair(A.Model.Entity.Pairs[I]) then
          begin
            Other := FindEntity(A.Model.Entity.Pairs.ValueFromIndex[I]);
            if (Other <> nil) and SameText(Other.ClassName_, D3ValueToString(Args[0])) then
              Targets := Concat(Targets, [EntityHandle(Other)]);
          end;
        if Length(Targets) > 0 then
          EventResult := D3EntityValue(Targets[Random(Length(Targets))])
        else
          EventResult := D3EntityValue(0);
      end;
    { no physics objects or ragdolls: nothing to throw }
    'throwMoveable':
      { idAI::Event_ThrowMoveable: lets go of a moveable bound to it }
      for Mov in FMoveables do
        if (FindBinding(Mov.Brush.Scene) <> nil) and
           (FindBinding(Mov.Brush.Scene).Parent = A.Model.Holder) then
        begin
          Unbind(Mov.Brush.Scene);
          Break;
        end;
    'throwAF', 'becomeRagdoll': EventResult := D3EntityValue(0);
    'chooseObjectToThrow':
      begin
        { idAI_Vagary::Event_ChooseObjectToThrow( mins, maxs, speed,
          minDist, offset ): a moveable in the box around it, far enough
          from the enemy's eyes, not behind it, that it can throw there }
        EventResult := D3EntityValue(0);
        if A.HasEnemy and (FMoveables.Count > 0) then
        begin
          Pos := CgeToD3(A.Model.Holder.Translation);
          Eye := CgeToD3(FPlayerEye);
          J := Random(FMoveables.Count);
          for I := 0 to FMoveables.Count - 1 do
          begin
            Mov := FMoveables[(J + I) mod FMoveables.Count];
            if Mov.Brush.Hidden then
              Continue;
            Other3 := Mov.Origin;
            if (Other3.X < Pos.X + Args[0].V.X) or (Other3.Y < Pos.Y + Args[0].V.Y) or
               (Other3.Z < Pos.Z + Args[0].V.Z) or (Other3.X > Pos.X + Args[1].V.X) or
               (Other3.Y > Pos.Y + Args[1].V.Y) or (Other3.Z > Pos.Z + Args[1].V.Z) then
              Continue;
            if (Other3 - Eye).Length < ArgF(3) then
              Continue;
            { behind it: the throw would go through it }
            if SegmentToPlayerDistance(D3ToCge(Other3), D3ToCge(Eye), A.Model.Holder.Translation,
                 A.Model.Holder.Translation + Vector3(0, 72, 0)) <
               (16 + Max(Mov.HalfSize.X, Mov.HalfSize.Y)) then
              Continue;
            if BallisticDir(Other3 + Vector3(0, 0, ArgF(4)), Eye, ArgF(2), 1066, Dir) then
            begin
              EventResult := D3EntityValue(EntityHandle(Mov.Brush.Entity));
              Break;
            end;
          end;
        end;
      end;
    'throwObjectAtEnemy':
      begin
        { idAI_Vagary::Event_ThrowObjectAtEnemy( entity, speed ) }
        Mov := MoveableOf(HandleEntity(Args[0].E));
        if Mov <> nil then
        begin
          if A.HasEnemy then
            BallisticDir(Mov.Origin, CgeToD3(FPlayerEye), ArgF(1), 1066, Dir)
          else
            Dir := D3Forward(0, A.Yaw);
          ThrowMoveable(Mov, Dir * ArgF(1));
          WritelnLog('Doom3World', '%s throws %s', [A.Model.Entity.Name, Mov.Brush.Entity.Name]);
        end;
      end;
    'numSmokeEmitters': EventResult := D3FloatValue(0);
    'enableClip', 'disableClip', 'enableGravity', 'disableGravity', 'enableAFPush',
    'disableAFPush', 'allowHiddenMovement', 'triggerParticles', 'shrivel',
    'stopRagdoll':
      ;
    'preBurn':
      { idAI::Event_PreBurn: no shadow }
      A.Model.Instance.Scene.CastShadows := False;
    'burn':
      ActorBurn(A);
    'clearBurn':
      begin
        A.Model.Instance.Scene.CastShadows := not A.Model.Entity.BoolValue('noshadows');
        A.BurnTime := 0;
        A.BurnMeshes := nil;
      end;
    'getSize': EventResult := D3VectorValue(Vector3(32, 32, 72));
    else
      Result := False;
  end;
end;

procedure TD3Game.UpdateLook(const A: TD3Actor; const SecondsPassed: Single);
var
  Origin, Eye, Focus, Dir: TVector3;
  Target, Ease: TVector2;
  Other: TD3MapEntity;
  Other2: TD3Actor;
  HasFocus: Boolean;
  I: Integer;
begin
  if Length(A.LookJoints) = 0 then
    Exit;
  if (A.Monster <> nil) and (A.Monster.State = msDead) then
  begin
    A.Model.Instance.ClearJointMods;
    Exit;
  end;
  { where it looks: its focus while it lasts, else straight ahead }
  Origin := CgeToD3(A.Model.Holder.Translation);
  Eye := Origin + Vector3(0, 0, 64);
  { scripts renew short looks (lookAt( talkTo, 0.1 )) every frame: one
    lasts through the frame it ends in, also when frames are long }
  HasFocus := (A.FocusTarget <> 0) and (FTime < A.FocusUntil + SecondsPassed);
  if HasFocus then
  begin
    if A.FocusTarget = PlayerHandle then
      { a little under the player's eyes (eye_verticle_offset) }
      Focus := CgeToD3(FPlayerEye) - Vector3(0, 0, 5)
    else
    begin
      Other2 := nil;
      for I := 0 to FActors.Count - 1 do
        if FActors[I].Handle = A.FocusTarget then
          Other2 := FActors[I];
      if Other2 <> nil then
        Focus := CgeToD3(Other2.Model.Holder.Translation) + Vector3(0, 0, 64)
      else
      begin
        Other := HandleEntity(A.FocusTarget);
        if Other <> nil then
          Focus := Other.Origin
        else
          HasFocus := False;
      end;
    end;
  end;
  if HasFocus then
  begin
    { yaw from the origin, pitch from the eyes }
    Dir := Focus - Origin;
    Target.Y := RadToDeg(ArcTan2(Dir.Y, Dir.X)) - A.Yaw;
    Target.Y := Target.Y - 360 * Floor((Target.Y + 180) / 360);
    Dir := Focus - Eye;
    Target.X := -RadToDeg(ArcTan2(Dir.Z, Sqrt(Sqr(Dir.X) + Sqr(Dir.Y))));
    Target.X := EnsureRange(Target.X, A.LookMin.X, A.LookMax.X);
    Target.Y := EnsureRange(Target.Y, A.LookMin.Y, A.LookMax.Y);
  end else
    Target := TVector2.Zero;
  { head_focus_rate is per game frame (60 a second) }
  Ease := Vector2(1, 1) * (1 - Power(1 - EnsureRange(A.HeadFocusRate, 0, 1), SecondsPassed * 60));
  A.LookAngles := A.LookAngles + (Target - A.LookAngles) * Ease.X;
  if (Abs(A.LookAngles.X) < 0.05) and (Abs(A.LookAngles.Y) < 0.05) and not HasFocus then
  begin
    A.LookAngles := TVector2.Zero;
    A.Model.Instance.ClearJointMods;
    Exit;
  end;
  for I := 0 to High(A.LookJoints) do
    A.Model.Instance.SetJointMod(A.LookJoints[I].Joint, QuatFromAngles(
      A.LookAngles.X * A.LookJoints[I].Scale.X, A.LookAngles.Y * A.LookJoints[I].Scale.Y, 0));
end;

procedure TD3Game.UpdateActors(const SecondsPassed: Single);
var
  A: TD3Actor;
  Ch: Integer;
  C, Torso, Legs, Body: TD3ActorChannel;
  Pos, Dir, Waypoint, SteerDir: TVector3;
  Dist, Step, Speed, Delta, Turn, Arrive: Single;
  BodyKey, TorsoKey: String;
  TorsoAction, Split, ClosedOff: Boolean;
begin
  for A in FActors do
  begin
    { out of the player's PVS: its scripts wait (idAI::Think) }
    if CheckDormant(A.Model) then
      Continue;
    { idPhysics_Monster's gravity: a walking monster placed a little above
      the floor lands on it (monorail's commando 19 stands 2.7 lower in
      Doom 3 than the map's origin). Its second frame, when its script's
      init set a flier flying; at most 16 down, not moved by its anims or
      a walk (they step onto the floor anyway). Env CD3_ACTOR_LANDS=0 off. }
    Inc(A.ThinkFrames);
    if ActorLands and not A.Settled and (A.ThinkFrames >= 2) then
    begin
      A.Settled := True;
      if (A.MoveType in [MoveTypeAnim, MoveTypeSlide]) and A.Model.Holder.Exists and
         MapRayDown(A.Model.Holder.Translation + Vector3(0, 24, 0), 24 + 16, Dist) and
         (Dist > 24.05) then
      begin
        WritelnLog('Doom3World', '%s lands on the floor %.2f below', [A.Model.Entity.Name, Dist - 24]);
        A.Model.Holder.Translation := A.Model.Holder.Translation - Vector3(0, Dist - 24, 0);
      end;
    end;
    { state switches asked last frame }
    if A.HasIdeal then
    begin
      A.HasIdeal := False;
      A.StateName := A.IdealName;
      FScript.RestartThread(A.Main, A.IdealFunction, A.Handle);
    end;
    for Ch := Low(A.Channels) to High(A.Channels) do
    begin
      C := A.Channels[Ch];
      if C.HasPending then
      begin
        C.HasPending := False;
        C.StateName := C.PendingName;
        FScript.RestartThread(C.Thread, C.PendingFunction, A.Handle);
      end;
    end;

    if not A.Thinking then
    begin
      { stopThinking: its threads end; its anims play in place again }
      A.Model.Instance.LockOrigin := False;
      A.Main.State := tsDone;
      for Ch := Low(A.Channels) to High(A.Channels) do
        A.Channels[Ch].Thread.State := tsDone;
      Continue;
    end;

    { the body plays a torso action (playAnim, until done), else the legs'
      anim, else the torso's (idle) }
    Torso := A.Channels[1];
    Legs := A.Channels[2];
    TorsoAction := (Torso.AnimName <> '') and not Torso.AnimLoop and
      (FTime - Torso.AnimStart < Torso.AnimLength);
    { idAnimator: the torso's action on its joints, the legs walking on the
      others; a channel playing idleAnim follows the other's action
      (idActor::SyncAnimChannels), so the whole body plays it }
    Split := TorsoAction and TorsoChannels and (Legs.AnimName <> '') and
      not Legs.Idle and not Legs.Disabled and not Torso.Disabled and
      A.Model.Instance.HasTorsoChannel;
    if TorsoAction and not Split then
      Body := Torso
    else
    if Legs.AnimName <> '' then
      Body := Legs
    else
      Body := Torso;
    BodyKey := Body.AnimName + ':' + FloatToStr(Body.AnimStart);
    TorsoKey := Torso.AnimName + ':' + FloatToStr(Torso.AnimStart);
    if Split then
    begin
      if TorsoKey <> A.TorsoKey then
      begin
        { the body played this action until now (the legs started
          walking): the torso goes on from where it was }
        if A.BodyKey = TorsoKey then
          A.Model.Instance.PlayTorsoAnim(Torso.AnimName, False, Torso.AnimBlend / 24,
            A.Model.Instance.AnimTime)
        else
          A.Model.Instance.PlayTorsoAnim(Torso.AnimName, False, Torso.AnimBlend / 24);
        A.TorsoKey := TorsoKey;
        if FTorsoSplitLogs < 10 then
        begin
          Inc(FTorsoSplitLogs);
          WritelnLog('%s plays %s on its torso, its legs %s', [A.Model.Entity.Name,
            Torso.AnimName, Legs.AnimName]);
        end;
      end;
    end else
    if A.TorsoKey <> '' then
    begin
      if (Body = Torso) and (BodyKey = A.TorsoKey) then
      begin
        { the legs stopped mid action: the whole body plays it on, from
          the torso's time }
        A.Model.Instance.PlayAnim(Body.AnimName, Body.AnimLoop, Body.AnimBlend / 24,
          A.Model.Instance.TorsoTime);
        A.BodyKey := BodyKey;
        A.Model.Instance.PlayTorsoAnim('');
      end else
        { the action is over: the torso's joints back to the legs' anim }
        A.Model.Instance.PlayTorsoAnim('', False, Torso.AnimBlend / 24);
      A.TorsoKey := '';
    end;
    if (Body.AnimName <> '') and (BodyKey <> A.BodyKey) then
    begin
      A.BodyKey := BodyKey;
      A.Model.Instance.PlayAnim(Body.AnimName, Body.AnimLoop, Body.AnimBlend / 24);
    end;

    { AI_PAIN lasts the frame of the hit }
    if A.PainFrames > 0 then
      Dec(A.PainFrames)
    else
      A.SetFlag('AI_PAIN', 0);

    { chasing the player: the goal follows it, done within melee range }
    if A.ChaseEnemy then
    begin
      if not A.HasEnemy or PlayerDead then
      begin
        A.ChaseEnemy := False;
        A.Moving := False;
      end else
      begin
        A.Goal := CgeToD3(PlayerFeet);
        A.Moving := True;
      end;
    end;

    { walking to the goal at the speed of the walk animation (its origin
      joint stays put: the entity moves instead); flying (idAI::FlyMove);
      static and dead ones stay }
    Pos := CgeToD3(A.Model.Holder.Translation);
    ClosedOff := False;
    { actors standing still move by their animation (dodges, characters'
      path anims; idAI's AnimMove): the mesh's origin stays, the entity
      moves by its delta }
    A.Model.Instance.LockOrigin := True;
    if A.MoveType = MoveTypeFly then
      UpdateFlying(A, SecondsPassed)
    else
    if A.MoveType in [MoveTypeDead, MoveTypeStatic] then
    begin
      A.Moving := False;
      A.ChaseEnemy := False;
    end else
    if not A.Moving and not A.Model.Instance.LastOriginDelta.IsZero then
    begin
      Dir := A.Model.Instance.LastOriginDelta;
      Dir := Vector3(Dir.X * Cos(DegToRad(A.Yaw)) - Dir.Y * Sin(DegToRad(A.Yaw)),
        Dir.X * Sin(DegToRad(A.Yaw)) + Dir.Y * Cos(DegToRad(A.Yaw)), 0);
      A.Model.Holder.Translation := D3ToCge(KeepOffPlayer(A.Model, A.Monster, Pos,
        CgeToD3(WalkStep(A.Model, A.Monster, A.Model.Holder.Translation, D3ToCge(Dir), ActorRadius(A), ActorHeight(A))),
        False, Pos));
    end else
    if A.Moving then
    begin
      Dir := Vector3(A.Goal.X - Pos.X, A.Goal.Y - Pos.Y, 0);
      Dist := Dir.Length;
      { around walls: towards the next point of the AAS route }
      Waypoint := RouteWaypoint(A.Route, Pos, A.Goal, A.Model, ActorRadius(A));
      { no way to its enemy while a door is locked }
      ClosedOff := A.ChaseEnemy and A.Route.ClosedOff;
      SteerDir := Vector3(Waypoint.X - Pos.X, Waypoint.Y - Pos.Y, 0);
      if SteerDir.Length < 0.5 then
        SteerDir := Dir;
      Speed := A.Model.Instance.AnimSpeed;
      if Speed < 10 then
        Speed := 80;
      Step := Speed * SecondsPassed;
      if A.ChaseEnemy then
        Arrive := A.MeleeRange
      else
        Arrive := Max(Step, 4);
      if Dist <= Arrive then
      begin
        if not A.ChaseEnemy then
          Pos := Vector3(A.Goal.X, A.Goal.Y, Pos.Z);
        A.Moving := False;
        A.ChaseEnemy := False;
      end else
      begin
        A.IdealYaw := RadToDeg(ArcTan2(SteerDir.Y, SteerDir.X));
        SteerDir := SteerDir.Normalize;
        if ClosedOff then
          { it stands and faces its enemy; its script's chase ends, looks
            for attacks and asks for the next one }
          A.IdealYaw := RadToDeg(ArcTan2(Dir.Y, Dir.X))
        else
        if A.Monster <> nil then
          { monsters collide with the world, and walk around each other
            and moveables }
          Pos := CgeToD3(WalkStep(A.Model, A.Monster, A.Model.Holder.Translation,
            D3ToCge(AvoidObstacles(A.Monster, Pos, SteerDir, Dist, Step, SecondsPassed)),
            A.Monster.Radius, A.Monster.Height))
        else
          Pos := Pos + SteerDir * Min(Step, Dist);
        Pos := KeepOffPlayer(A.Model, A.Monster, CgeToD3(A.Model.Holder.Translation), Pos,
          A.Monster = nil, A.Goal);
      end;
      A.Model.Holder.Translation := D3ToCge(Pos);
    end;

    { what it knows of its enemy }
    if A.HasEnemy then
    begin
      { its enemy, seen also under notarget (deltax's bernie, woken by a
        trigger, stays in combat) }
      A.SetFlag('AI_ENEMY_VISIBLE', Ord(ActorCanSeePlayer(A, False, True)));
      A.SetFlag('AI_ENEMY_IN_FOV', Ord(ActorCanSeePlayer(A, True, True)));
      A.SetFlag('AI_ENEMY_DEAD', Ord(PlayerDead));
    end else
    begin
      A.SetFlag('AI_ENEMY_VISIBLE', 0);
      A.SetFlag('AI_ENEMY_IN_FOV', 0);
    end;

    if A.MoveType = MoveTypeFly then
      ClosedOff := A.Moving and A.ChaseEnemy and A.Route.ClosedOff;

    { turning at turn_rate }
    Delta := A.IdealYaw - A.Yaw;
    Delta := Delta - 360 * Floor((Delta + 180) / 360);
    Turn := A.TurnRate * SecondsPassed;
    if Abs(Delta) <= Turn then
      A.Yaw := A.IdealYaw
    else
      A.Yaw := A.Yaw + Sign(Delta) * Turn;
    { each anim delta moves it once }
    A.Model.Instance.LastOriginDelta := TVector3.Zero;
    if A.MoveType = MoveTypeFly then
      SetD3Rotation(A.Model.Holder, AnglesMatrix(Vector3(A.FlyPitch, A.Yaw, A.FlyRoll)))
    else
      SetD3Rotation(A.Model.Holder, YawMatrix(A.Yaw));
    { waitMove ends with the move }
    if A.WaitMove and not A.Moving then
    begin
      A.WaitMove := False;
      if A.WaitAction = '<move>' then
        A.WaitAction := '';
    end;

    { the flags idAI keeps for the script }
    A.SetFlag('AI_FORWARD', Ord(A.Moving and not ClosedOff));
    A.SetFlag('AI_MOVE_DONE', Ord(not A.Moving));
    A.SetFlag('AI_ONGROUND', 1);
    A.SetFlag('AI_DEST_UNREACHABLE', Ord(ClosedOff));
    A.SetFlag('AI_TALK', Ord(A.TalkTarget <> 0));
    { a multiframe attack (attack_begin, chargeAttack) hurts on touch }
    if (A.Attack <> '') and ActorTestMelee(A) then
      ActorDirectDamage(A, A.Attack);
    UpdateLook(A, SecondsPassed);
  end;
end;

destructor TD3Projectile.Destroy;
begin
  FreeAndNil(Visual);
  FreeAndNil(Light);
  inherited Destroy;
end;

destructor TD3FadingLight.Destroy;
begin
  FreeAndNil(Light);
  inherited Destroy;
end;

function TD3Game.NewProjectileLight(const Shader: String; const Color: TVector3;
  const Radius: Single; const PosD3: TVector3): TCastlePointLight;
begin
  Result := TCastlePointLight.Create(nil);
  Result.Translation := D3ToCge(PosD3);
  Result.CastShadows := False;
  Result.Radius := Max(1, Radius);
  { a light volume like the map's, or every shape it reaches links a new
    shader program }
  if FMap.DynamicLightVolume(Result, PosD3, Max(1, Radius), FMap.PointLightProfile(Shader)) then
    FMap.SetDynamicLightImages(Result, Shader);
  SetProjectileLightColor(Result, Color);
  FMap.Add(Result);
end;

procedure TD3Game.SetProjectileLightColor(const L: TCastlePointLight; const Color: TVector3);
begin
  { like the map's lights (TDoom3Map.ApplyLightColor): through the light's
    shader, colors over 1 raise the intensity }
  FMap.SetDynamicLightColor(L, Color, FMap.LightIntensity);
end;

procedure TD3Game.UpdateProjectileLights;
var
  I: Integer;
  P: TD3Projectile;
  F: TD3FadingLight;
  Pos: TVector3;
  Frac: Single;
begin
  for P in FProjectiles do
    if P.Light <> nil then
    begin
      { light_offset is along the flight (forward, left, up) }
      Pos := CgeToD3(P.Position);
      if not P.LightOffset.IsZero and not P.Velocity.IsZero then
        Pos := Pos + AxisToWorld(AxisFromDirection(CgeToD3(P.Velocity)), P.LightOffset);
      P.Light.Translation := D3ToCge(Pos);
      { the volume's size, not the light's Radius (its box's corner) }
      FMap.MoveDynamicLightVolume(P.Light, Pos, P.LightRadius);
    end;
  for I := FFadingLights.Count - 1 downto 0 do
  begin
    F := FFadingLights[I];
    Frac := (FTime - F.Start) / Max(0.001, F.FadeTime);
    if Frac >= 1 then
      FFadingLights.Delete(I)
    else
      SetProjectileLightColor(F.Light, F.Color * (1 - Frac));
  end;
end;

{ Particles and FX ---------------------------------------------------------- }

destructor TD3Fx.Destroy;
var
  I: Integer;
begin
  for I := 0 to High(Actions) do
    FreeAndNil(Actions[I].Light);
  inherited;
end;

function TD3Game.AddEmitter(const DeclName: String; const Origin: TVector3; const Axis: TD3Axis;
  const OneShot: Boolean; const Who: String): TD3ParticleEmitter;
var
  Decl: TD3ParticleDecl;
  Key: String;
begin
  Decl := ParticleDecl(DeclName);
  if Decl = nil then
  begin
    Key := 'particle ' + LowerCase(DeclName);
    if FUnsupported.IndexOf(Key) < 0 then
    begin
      FUnsupported.Add(Key);
      WritelnWarning('Doom3World', 'Particle "%s" not found (%s)', [DeclName, Who]);
    end;
    Exit(nil);
  end;
  Result := TD3ParticleEmitter.Create(Decl, FTime);
  Result.Origin := Origin;
  Result.Axis := Axis;
  Result.OneShot := OneShot;
  Result.Name := Who;
  FMap.Add(Result.Scene);
  FEmitters.Add(Result);
  { the first smoke of each kind: one-shot emitters can be gone before a
    "particles" listing sees them (a slow frame compiling their shaders) }
  if OneShot and (FOneShotSeen.IndexOf(Who) < 0) then
  begin
    FOneShotSeen.Add(Who);
    WritelnLog('Particles', 'First %s: %s (%d stages)', [Who, Decl.Name, Decl.Stages.Count]);
  end;
end;

function TD3Game.EmitSmoke(const DeclName, Who: String; const Position: TVector3;
  const Axis: TD3Axis): TD3ParticleEmitter;
begin
  Result := AddEmitter(DeclName, CgeToD3(Position), Axis, True, Who);
end;

function D3CinematicAI(const E: TD3MapEntity): Boolean;
begin
  Result := (E.Value('spawnclass') = 'idAI') and (E.IntValue('num_cinematics', 0) > 0);
end;

function D3IsMonster(const E: TD3MapEntity): Boolean;
begin
  { not the ones playing a cinematic (num_cinematics); a "cinematic" 1
    AI is a monster like any other in Doom 3 (it also thinks while a
    cinematic runs), unless CD3_CINEMATIC_SCRIPTS=0: then the cinematics'
    actors that borrow a monster's script object (hell1_cin_guardian) only
    play their anims }
  if D3CinematicAI(E) then
    Exit(False);
  Result := (Copy(LowerCase(E.ClassName_), 1, 8) = 'monster_') or
    ((E.Value('spawnclass') = 'idAI') and (Copy(LowerCase(E.Value('scriptobject')), 1, 8) = 'monster_') and
     (CinematicScripts or not E.BoolValue('cinematic')));
end;

function TD3Game.SpawnEmitterEntity(const E: TD3MapEntity; const ModelName: String): TD3EmitterEntity;
begin
  Result := TD3EmitterEntity.Create;
  Result.Entity := E;
  Result.Emitter := AddEmitter(ModelName, E.Origin, E.Rotation, False, E.Name);
  if Result.Emitter = nil then
  begin
    FreeAndNil(Result);
    Exit;
  end;
  Result.Emitter.Persistent := True;
  Result.Emitter.EntityColor := Vector4(E.VectorValue('_color', Vector3(1, 1, 1)), 1);
  { idFuncEmitter: start_off, or hidden until shown }
  Result.On := not E.BoolValue('start_off') and not E.BoolValue('hide');
  Result.Emitter.Enabled := Result.On;
  FEmitterEntities.Add(Result);
end;

procedure TD3Game.StartActorEmitter(const ME: TD3ModelEntity; const AName, JointName, Particle: String);
var
  D: TD3Md5DeformEmitter;
  Em: TD3ParticleEmitter;
  J: Integer;
  DeclName: String;
begin
  if (ME = nil) or (ME.Instance = nil) then
    Exit;
  for D in FMd5Deforms do
    if (D.Model = ME) and SameText(D.ScriptName, AName) then
      Exit;
  J := ME.Instance.Model.JointIndex(JointName);
  if J < 0 then
    Exit;
  DeclName := Particle;
  if SameText(ExtractFileExt(DeclName), '.prt') then
    DeclName := ChangeFileExt(DeclName, '');
  Em := AddEmitter(DeclName, CgeToD3(ME.Holder.WorldTranslation), IdentityAxis, False,
    'startEmitter ' + AName + ' of ' + ME.Entity.Name);
  if Em = nil then
    Exit;
  Em.Persistent := True;
  D := TD3Md5DeformEmitter.Create;
  D.Model := ME;
  D.Emitter := Em;
  D.Joint := ME.Instance.Model.Joints[J].Name;
  D.JointIndex := J;
  D.AtJoint := True;
  D.ScriptName := AName;
  FMd5Deforms.Add(D);
  WritelnLog('Doom3World', '%s starts the emitter %s (%s at %s)', [ME.Entity.Name, AName, DeclName, D.Joint]);
end;

procedure TD3Game.StopActorEmitter(const ME: TD3ModelEntity; const AName: String);
var
  I: Integer;
begin
  for I := FMd5Deforms.Count - 1 downto 0 do
    if (FMd5Deforms[I].Model = ME) and (FMd5Deforms[I].ScriptName <> '') and
       SameText(FMd5Deforms[I].ScriptName, AName) then
    begin
      { idAI::StopEmitter removes it: its particles finish by themselves }
      FMd5Deforms[I].Emitter.Stopped := True;
      FMd5Deforms[I].Emitter.Persistent := False;
      FMd5Deforms.Delete(I);
      WritelnLog('Doom3World', '%s stops the emitter %s', [ME.Entity.Name, AName]);
    end;
end;

function TD3Game.EmitterEntityOf(const E: TD3MapEntity): TD3EmitterEntity;
begin
  for Result in FEmitterEntities do
    if Result.Entity = E then
      Exit;
  Result := nil;
end;

function TD3Game.EntityOriginNow(const E: TD3MapEntity): TVector3;
var
  T: TCastleTransform;
  I: Integer;
begin
  T := TransformOf(E.Name);
  if T <> nil then
    Exit(CgeToD3(T.WorldTranslation));
  Result := E.Origin;
  for I := 0 to High(FPointBindings) do
    if FPointBindings[I].Entity = E then
    begin
      Result := CgeToD3((FPointBindings[I].Master.Transform * FPointBindings[I].MasterStartInv).
        MultPoint(D3ToCge(E.Origin)));
      Exit;
    end;
end;

procedure TD3Game.SetFuncPortal(const E: TD3MapEntity; const Blocked: Boolean);
var
  P: Integer;
  Portals: TD3IntArray;
  B: TD3BrushEntity;
  Box: TBox3D;
begin
  if FMap.Portals = nil then
    Exit;
  { idFuncPortal: the portal in its bounds grown by 32 }
  B := FMap.FindBrush(E.Name);
  if (B <> nil) and not B.Scene.BoundingBox.IsEmpty then
    Box := B.Scene.WorldBoundingBox
  else
    Box := Box3DAroundPoint(D3ToCge(E.Origin), 64);
  Portals := FMap.Portals.PortalsInBox(Box.Grow(32));
  for P in Portals do
    FMap.Portals.PortalClosed[P] := Blocked;
  E.SetValue('cd3_portal_blocked', IntToStr(Ord(Blocked)));
  WritelnLog('Doom3World', 'Portal %s %s (%d portals)', [E.Name, BoolToStr(Blocked, 'blocked', 'open'),
    Length(Portals)]);
end;

{ A quaternion turning vectors like the Doom 3 matrix M (rows = the turned
  axes, v * M), in Doom3Md5's QuatRotate convention: CGE's
  QuatFromRotationMatrix of M or of its transpose, the one that turns the
  x axis into M's first row. }
function D3MatrixQuat(const M: TMatrix3): TQuaternion;
var
  T: TMatrix3;
  I, J: Integer;
begin
  Result := QuatFromRotationMatrix(M);
  if (QuatRotate(Result, Vector3(1, 0, 0)) - Vector3(M.Data[0, 0], M.Data[0, 1], M.Data[0, 2])).Length < 1e-3 then
    Exit;
  for I := 0 to 2 do
    for J := 0 to 2 do
      T.Data[I, J] := M.Data[J, I];
  Result := QuatFromRotationMatrix(T);
end;

procedure TD3Game.SpawnHangingFigures;
var
  E: TD3MapEntity;
  ME: TD3ModelEntity;
  Def: TStringList;
  AF: TD3ArticulatedFigure;
  C: TD3AFConstraint;
  AFName, SpawnClass: String;
  Hangs: Boolean;
  R: TD3Ragdoll;
begin
  if GetEnvironmentVariable('CD3_HANGING_AF') = '0' then
    Exit;
  if FHangingFigures = nil then
    FHangingFigures := specialize TObjectList<TD3Ragdoll>.Create(True);
  for E in FMap.MapFile.Entities do
  begin
    if (E.Value('bind') = '') or (Copy(LowerCase(E.ClassName_), 1, 11) = 'env_ragdoll') or
       (Copy(LowerCase(E.ClassName_), 1, 11) = 'env_harvest') then
      Continue;
    Def := Decls.EntityDef(E.ClassName_);
    if Def = nil then
      Continue;
    SpawnClass := Def.Values['spawnclass'];
    if not SameText(SpawnClass, 'idAFEntity_Generic') then
      Continue;
    AFName := E.Value('articulatedFigure');
    if AFName = '' then
      AFName := Def.Values['articulatedFigure'];
    AF := ArticulatedFigure(AFName);
    if AF = nil then
      Continue;
    Hangs := False;
    for C in AF.Constraints do
      if SameText(C.Body2, 'world') then
        Hangs := True;
    if not Hangs then
      Continue;
    ME := FMap.FindModelEntity(E.Name);
    if (ME = nil) or (ME.Instance = nil) then
      Continue;
    R := TD3Ragdoll.Create(ME.Instance, AF, @WorldHit, True);
    FHangingFigures.Add(R);
    WritelnLog('Doom3World', 'Hanging figure %s on %s: %s', [E.Name, E.Value('bind'), R.Description]);
  end;
end;

procedure TD3Game.UpdateHangingFigures(const SecondsPassed: Single);
var
  R: TD3Ragdoll;
begin
  if FHangingFigures <> nil then
    for R in FHangingFigures do
      R.Update(SecondsPassed);
end;

procedure TD3Game.PoseEnvRagdolls;
var
  E: TD3MapEntity;
  ME: TD3ModelEntity;
  Def: TStringList;
  AF: TD3ArticulatedFigure;
  Body: TD3AFBody;
  BindPose, Pose: TD3JointArray;
  Parts: TStringArray;
  EntRot, EntRotT, Rw, Rm: TMatrix3;
  Ow, Om, Ob: TVector3;
  Rq: TQuaternion;
  J, I, K, Posed, Count: Integer;
  Defined: Boolean;
  AFName: String;
begin
  Count := 0;
  for E in FMap.MapFile.Entities do
  begin
    { (d3xp's env_harvest_* bodies lie the same way) }
    if (Copy(LowerCase(E.ClassName_), 1, 11) <> 'env_ragdoll') and
       (Copy(LowerCase(E.ClassName_), 1, 11) <> 'env_harvest') then
      Continue;
    ME := FMap.FindModelEntity(E.Name);
    if (ME = nil) or (ME.Instance = nil) then
      Continue;
    AFName := E.Value('articulatedFigure');
    if AFName = '' then
    begin
      Def := Decls.EntityDef(E.ClassName_);
      if Def <> nil then
        AFName := Def.Values['articulatedFigure'];
    end;
    AF := ArticulatedFigure(AFName);
    if AF = nil then
      Continue;
    BindPose := ME.Instance.Model.Joints;
    Pose := Copy(BindPose);
    EntRot := E.Rotation;
    for I := 0 to 2 do
      for K := 0 to 2 do
        EntRotT.Data[I, K] := EntRot.Data[K, I];
    Posed := 0;
    for Body in AF.Bodies do
    begin
      Parts := E.Value('body ' + Body.Name).Split([' ', #9], TStringSplitOptions.ExcludeEmpty);
      if Length(Parts) < 6 then
        Continue;
      { the body's world place and angles (idAF::LoadState), into the
        entity's model space }
      Ow := Vector3(D3StrToFloat(Parts[0]), D3StrToFloat(Parts[1]), D3StrToFloat(Parts[2]));
      Rw := AnglesMatrix(Vector3(D3StrToFloat(Parts[3]), D3StrToFloat(Parts[4]), D3StrToFloat(Parts[5])));
      Om := D3VecMat(Ow - E.Origin, EntRotT);
      for I := 0 to 2 do
        for K := 0 to 2 do
          Rm.Data[I, K] := D3VecMat(Vector3(Rw.Data[I, 0], Rw.Data[I, 1], Rw.Data[I, 2]), EntRotT).Data[K];
      { the body in the bind pose: its origin, axes along the model's }
      Ob := Body.Origin.Evaluate(BindPose, Defined);
      if not Defined then
        Continue;
      Rq := D3MatrixQuat(Rm);
      for J in Body.JointList(BindPose) do
        if (J >= 0) and (J <= High(Pose)) then
        begin
          Pose[J].Position := Om + QuatRotate(Rq, BindPose[J].Position - Ob);
          Pose[J].Orientation := QuatNormalize(QuatMultiply(Rq, BindPose[J].Orientation));
        end;
      Inc(Posed);
    end;
    if Posed = 0 then
      Continue;
    ME.Instance.SetPose(Pose);
    ME.Instance.PoseLocked := True;
    Inc(Count);
  end;
  if Count > 0 then
    WritelnLog('Doom3World', 'Ragdoll entities posed from their bodies: %d', [Count]);
end;

procedure TD3Game.SpawnFuncPortals;
var
  E: TD3MapEntity;
begin
  for E in FMap.MapFile.Entities do
    if SameText(E.ClassName_, 'func_portal') then
      SetFuncPortal(E, E.BoolValue('start_on'));
end;

procedure TD3Game.SpawnParticleDeforms;
var
  D: TD3ParticleDeform;
  I, Count, Emitting, N: Integer;
  E: TD3MapEntity;
  Rot: TMatrix3;
  Corners: array of TVector3;
  Em: TD3ParticleEmitter;
begin
  { R_ParticleDeform: the surface emits the material's particles along its
    normals (brush entities: placed at spawn, by their origin and
    rotation) }
  Count := 0;
  Emitting := 0;
  for D in FMap.ParticleDeforms do
  begin
    if Length(D.Points) < 3 then
      Continue;
    E := nil;
    if D.EntityName <> '' then
      E := FindEntity(D.EntityName);
    Corners := Copy(D.Points);
    if E <> nil then
    begin
      Rot := E.Rotation;
      for I := 0 to High(Corners) do
        Corners[I] := E.Origin + D3VecMat(Corners[I], Rot);
    end;
    Em := AddEmitter(D.Decl, Corners[0], TMatrix3.Identity, False, 'deform particle ' + D.Decl);
    if Em = nil then
      Continue;
    N := Em.SetSurface(Corners, D.PerTriangle);
    if N = 0 then
    begin
      { too small for a particle }
      FEmitters.Delete(FEmitters.Count - 1);
      Continue;
    end;
    Em.Persistent := True;
    Inc(Emitting);
    Inc(Count, N);
  end;
  if FMap.ParticleDeforms.Count > 0 then
    WritelnLog('Doom3World', 'Deform particles: %d surfaces, %d emit (%d particles)',
      [FMap.ParticleDeforms.Count, Emitting, Count]);
end;

{ A particle system's axis for a triangle's normal (R_ParticleDeform: the
  normal is the system's up, z) }
function ParticleDeformAxis(N: TVector3): TD3Axis;
var
  Fwd, Lft: TVector3;
  K: Integer;
begin
  if N.Length > 0 then
    N := N.Normalize
  else
    N := Vector3(0, 0, 1);
  if Abs(N.Z) < 0.9 then
    Fwd := TVector3.CrossProduct(N, Vector3(0, 0, 1)).Normalize
  else
    Fwd := TVector3.CrossProduct(N, Vector3(0, 1, 0)).Normalize;
  Lft := TVector3.CrossProduct(N, Fwd);
  for K := 0 to 2 do
  begin
    Result.Data[0, K] := Fwd.Data[K];
    Result.Data[1, K] := Lft.Data[K];
    Result.Data[2, K] := N.Data[K];
  end;
end;

procedure TD3Game.AddMd5ParticleDeforms(const ME: TD3ModelEntity);
var
  Md5: TD3Md5Model;
  Mesh: TD3Md5Mesh;
  SkinDecl: TD3Skin;
  MaterialName, DeclName: String;
  M: TD3Material;
  Positions, Corners: array of TVector3;
  I, T, J, Count: Integer;
  D: TD3Md5DeformEmitter;
  Em: TD3ParticleEmitter;
  Keys: TStringList;
  JointName: String;
begin
  Md5 := ME.Instance.Model;
  SkinDecl := nil;
  if ME.Instance.SkinName <> '' then
    SkinDecl := Decls.Skin(ME.Instance.SkinName);
  Count := 0;
  for I := 0 to Md5.Meshes.Count - 1 do
  begin
    Mesh := Md5.Meshes[I];
    MaterialName := Mesh.Shader;
    if SkinDecl <> nil then
      MaterialName := SkinDecl.Remap(MaterialName);
    M := Decls.Material(MaterialName);
    if not ((M.Deform = 'particle') or (M.Deform = 'particle2')) or (M.DeformTable = '') or
       (Length(Mesh.Tris) < 3) then
      Continue;
    DeclName := Trim(M.DeformTable);
    if Pos(' ', DeclName) > 0 then
      DeclName := Copy(DeclName, 1, Pos(' ', DeclName) - 1);
    { the bind pose says how much surface there is }
    SetLength(Positions, Length(Mesh.Verts));
    Md5.SkinMesh(I, Md5.Joints, Positions);
    SetLength(Corners, Length(Mesh.Tris));
    for T := 0 to High(Mesh.Tris) do
      Corners[T] := CgeToD3(Positions[Mesh.Tris[T]]);
    Em := AddEmitter(DeclName, Corners[0], ParticleDeformAxis(Vector3(0, 0, 1)), False,
      'deform particle ' + DeclName + ' of ' + ME.Entity.Name);
    if Em = nil then
      Continue;
    if Em.SetSurface(Corners, M.Deform = 'particle2') = 0 then
    begin
      { too small for a particle (a helmet's visor) }
      FEmitters.Delete(FEmitters.Count - 1);
      Continue;
    end;
    Em.Persistent := True;
    D := TD3Md5DeformEmitter.Create;
    D.Model := ME;
    D.Emitter := Em;
    D.MeshIndex := I;
    FMd5Deforms.Add(D);
    Inc(Count);
  end;
  { idAI::Spawn: "smokeParticleSystem*" keys, "<particle>-<joint>" (no
    dash: a joint of the particle's name), emitted at the joint every
    frame while shown (idAI::UpdateParticles): the lost soul's and the
    cacodemon's fire, Bernie's flames, the Cyberdemon's barrel smoke }
  Keys := TStringList.Create;
  try
    if ME.EntityDef <> nil then
      for I := 0 to ME.EntityDef.Count - 1 do
        if SameText(Copy(ME.EntityDef.Names[I], 1, 19), 'smokeparticlesystem') then
          Keys.Values[LowerCase(ME.EntityDef.Names[I])] := ME.EntityDef.ValueFromIndex[I];
    for I := 0 to ME.Entity.Pairs.Count - 1 do
      if SameText(Copy(ME.Entity.Pairs.Names[I], 1, 19), 'smokeparticlesystem') then
        Keys.Values[LowerCase(ME.Entity.Pairs.Names[I])] := ME.Entity.Pairs.ValueFromIndex[I];
    for I := 0 to Keys.Count - 1 do
    begin
      DeclName := Trim(Keys.ValueFromIndex[I]);
      if DeclName = '' then
        Continue;
      JointName := DeclName;
      T := Pos('-', DeclName);
      if T > 1 then
      begin
        JointName := Copy(DeclName, T + 1, MaxInt);
        DeclName := Copy(DeclName, 1, T - 1);
      end;
      if SameText(ExtractFileExt(DeclName), '.prt') then
        DeclName := ChangeFileExt(DeclName, '');
      J := Md5.JointIndex(JointName);
      if J < 0 then
        Continue;
      Em := AddEmitter(DeclName, CgeToD3(ME.Holder.WorldTranslation), ParticleDeformAxis(Vector3(0, 0, 1)), False,
        'smokeParticleSystem ' + DeclName + ' of ' + ME.Entity.Name);
      if Em = nil then
        Continue;
      Em.Persistent := True;
      D := TD3Md5DeformEmitter.Create;
      D.Model := ME;
      D.Emitter := Em;
      D.Joint := Md5.Joints[J].Name;
      D.JointIndex := J;
      D.AtJoint := True;
      FMd5Deforms.Add(D);
      Inc(Count);
    end;
  finally
    Keys.Free;
  end;
  if (Count > 0) and (FMd5DeformLogged.IndexOf(Md5.Name) < 0) then
  begin
    FMd5DeformLogged.Add(Md5.Name);
    WritelnLog('Doom3World', 'Particles on md5 models: %s, %d emitters (first: %s)',
      [Md5.Name, Count, ME.Entity.Name]);
  end;
end;

function TD3Game.SpawnAttachments(const ME: TD3ModelEntity): Integer;
var
  Keys: TStringList;
  Def, AttDef: TStringList;
  I, K, C, J: Integer;
  AttClass, JointName, AttName: String;
  Other: TD3MapEntity;
  Att: TD3ModelEntity;
  B: TD3BrushEntity;
  T: TCastleTransform;
  A: TD3Attachment;
  Pose: TD3JointArray;
  W: TMatrix4;
  JointAxis, NewAxis: TMatrix3;
  Dir, Offset, Angles: TVector3;
begin
  Result := 0;
  if (ME = nil) or (ME.Instance = nil) or (FMap.MapFile = nil) then
    Exit;
  { the entity's def_attach* keys, then its def's (spawnArgs.MatchPrefix) }
  Keys := TStringList.Create;
  try
    for I := 0 to ME.Entity.Pairs.Count - 1 do
      if SameText(Copy(ME.Entity.Pairs.Names[I], 1, 10), 'def_attach') then
        Keys.Values[LowerCase(ME.Entity.Pairs.Names[I])] := ME.Entity.Pairs.ValueFromIndex[I];
    Def := ME.EntityDef;
    if Def <> nil then
      for I := 0 to Def.Count - 1 do
        if SameText(Copy(Def.Names[I], 1, 10), 'def_attach') and
           (Keys.IndexOfName(LowerCase(Def.Names[I])) < 0) then
          Keys.Values[LowerCase(Def.Names[I])] := Def.ValueFromIndex[I];
    for I := 0 to Keys.Count - 1 do
    begin
      AttClass := Keys.ValueFromIndex[I];
      AttDef := Decls.EntityDef(AttClass);
      if (AttClass = '') or (AttDef = nil) then
        Continue;
      JointName := AttDef.Values['joint'];
      J := ME.Instance.Model.JointIndex(JointName);
      if J < 0 then
      begin
        WritelnWarning('Doom3World', 'Attachment %s of %s: no joint "%s"', [AttClass, ME.Entity.Name, JointName]);
        Continue;
      end;
      Offset := ParseVector3(AttDef.Values['origin'], TVector3.Zero);
      Angles := ParseVector3(AttDef.Values['angles'], TVector3.Zero);
      { a new entity: not touchable, not dropped to the floor }
      AttName := Format('%s_%s', [ME.Entity.Name, LowerCase(Keys.Names[I])]);
      Other := TD3MapEntity.Create;
      Other.SetValue('classname', AttClass);
      Other.SetValue('name', AttName);
      Other.SetValue('no_touch', '1');
      Other.SetValue('dropToFloor', '0');
      Other.SetValue('origin', CgeToD3(ME.Holder.Translation).ToString);
      FMap.MapFile.Entities.Add(Other);
      FEntities.AddOrSetValue(LowerCase(Other.Name), Other);
      FHandles.AddOrSetValue(LowerCase(Other.Name), FMap.MapFile.Entities.Count);
      B := nil;
      Att := FMap.SpawnModelEntity(Other);
      if Att <> nil then
        T := Att.Holder
      else
      begin
        B := FMap.SpawnStaticModelEntity(Other);
        if B = nil then
        begin
          WritelnWarning('Doom3World', 'Attachment %s of %s: no model', [AttClass, ME.Entity.Name]);
          Continue;
        end;
        T := B.Scene;
      end;
      { idActor::Attach: at the joint, its origin along the actor's axis,
        its angles turning the joint's axis }
      Pose := ME.Instance.Pose;
      W := ME.Holder.Transform * ME.Instance.Scene.Transform * JointMatrix(Pose[J]);
      for K := 0 to 2 do
      begin
        Dir := TVector3.Zero;
        Dir.Data[K] := 1;
        Dir := CgeToD3(W.MultDirection(D3ToCge(Dir))).Normalize;
        for C := 0 to 2 do
          JointAxis.Data[K, C] := Dir.Data[C];
      end;
      NewAxis := D3MatMul(AnglesMatrix(Angles), JointAxis);
      SetD3Rotation(T, NewAxis);
      T.Translation := W.MultPoint(TVector3.Zero) + ME.Holder.Transform.MultDirection(D3ToCge(Offset));
      BindToJoint(T, ME, JointName, True);
      A := TD3Attachment.Create;
      A.Owner := ME;
      A.Model := Att;
      A.Brush := B;
      FAttachments.Add(A);
      Inc(Result);
      if FAttachments.Count <= 3 then
        WritelnLog('Doom3World', 'Attachment %s (%s) on %s''s joint "%s" at %s',
          [AttName, AttClass, ME.Entity.Name, JointName, CgeToD3(T.Translation).ToString]);
    end;
  finally
    Keys.Free;
  end;
end;

procedure TD3Game.UpdateAttachments;
var
  A: TD3Attachment;
begin
  for A in FAttachments do
    if A.Model <> nil then
    begin
      if A.Model.Hidden <> A.Owner.Hidden then
        A.Model.Hidden := A.Owner.Hidden;
      if A.Model.Holder.Exists <> A.Owner.Holder.Exists then
        A.Model.Holder.Exists := A.Owner.Holder.Exists;
    end else
    if A.Brush.Hidden <> not A.Owner.Holder.Exists then
      A.Brush.SetHidden(not A.Owner.Holder.Exists);
end;

procedure TD3Game.UpdateMd5ParticleDeforms;
var
  ME: TD3ModelEntity;
  D: TD3Md5DeformEmitter;
  I, K, C: Integer;
  On: Boolean;
  W: TMatrix4;
  Corners: TD3Vector3Array;
  Pose: TD3JointArray;
  Dir: TVector3;
begin
  { models spawned since (scripts' lost souls) }
  for ME in FMap.Models do
    if not ME.ParticleDeformsChecked then
    begin
      ME.ParticleDeformsChecked := True;
      if (ME.Instance <> nil) and D3DrawParticleDeformSurfaces then
        AddMd5ParticleDeforms(ME);
    end;
  for I := FMd5Deforms.Count - 1 downto 0 do
  begin
    D := FMd5Deforms[I];
    ME := D.Model;
    On := ME.Holder.Exists and not ME.Hidden and ME.Instance.Scene.Exists and
      ME.Instance.Scene.Visible and not ME.DiedIntoModel;
    if D.Emitter.Enabled <> On then
      D.Emitter.Enabled := On;
    { out of the view's areas: no pose asked for (lazy poses) }
    if not On or not ME.Holder.Visible then
      Continue;
    if D.AtJoint then
    begin
      Pose := ME.Instance.Pose;
      if D.JointIndex > High(Pose) then
        Continue;
      { the joint's place and axis (idAnimator::GetJointTransform) }
      W := ME.Holder.Transform * ME.Instance.Scene.Transform * JointMatrix(Pose[D.JointIndex]);
      D.Emitter.Origin := CgeToD3(W.MultPoint(TVector3.Zero));
      for K := 0 to 2 do
      begin
        Dir := TVector3.Zero;
        Dir.Data[K] := 1;
        Dir := CgeToD3(W.MultDirection(D3ToCge(Dir))).Normalize;
        for C := 0 to 2 do
          D.Emitter.Axis.Data[K, C] := Dir.Data[C];
      end;
      Continue;
    end;
    { the mesh's triangles where the pose has them }
    if not ME.Instance.MeshCorners(D.MeshIndex, Corners) then
      Continue;
    W := ME.Holder.Transform * ME.Instance.Scene.Transform;
    for C := 0 to High(Corners) do
      Corners[C] := CgeToD3(W.MultPoint(Corners[C]));
    D.Emitter.MoveSurface(Corners);
  end;
end;

procedure TD3Game.SpawnEmitters;
var
  E: TD3MapEntity;
  Def: TStringList;
  ModelName, Cls: String;
  Em: TD3EmitterEntity;
  OnCount, FxCount, FxStarted: Integer;
begin
  OnCount := 0;
  FxCount := 0;
  FxStarted := 0;
  if FMap.MapFile = nil then
    Exit;
  for E in FMap.MapFile.Entities do
  begin
    if TDoom3Map.EntityInhibited(E) then
      Continue;
    Def := Decls.EntityDef(E.ClassName_);
    Cls := LowerCase(E.ClassName_);
    if (Cls = 'func_fx') or (E.Value('spawnclass') = 'idEntityFx') then
    begin
      Inc(FxCount);
      { idEntityFx::Spawn: unless "triggered", "test", "start" or a
        "restart" time activate it (its targets too) the next frame }
      if not E.BoolValue('triggered') and (E.BoolValue('test') or E.BoolValue('start') or
        (E.FloatValue('restart', 0) <> 0)) then
      begin
        PostFxEntity(E, FTime, False);
        Inc(FxStarted);
      end;
      Continue;
    end;
    ModelName := E.Value('model');
    if (ModelName = '') and (Def <> nil) then
      ModelName := Def.Values['model'];
    if not SameText(ExtractFileExt(ModelName), '.prt') then
      Continue;
    { an explosion shows its particles when it goes off }
    if E.Value('spawnclass') = 'idExplodable' then
      Continue;
    Em := SpawnEmitterEntity(E, ModelName);
    if Em = nil then
      Continue;
    if Em.On then
      Inc(OnCount);
  end;
  WritelnLog('Doom3World', 'Particles: %d emitter entities (%d on), %d fx entities (%d started)',
    [FEmitterEntities.Count, OnCount, FxCount, FxStarted]);
end;

function TD3Game.StartFx(const DeclName: String; const Origin: TVector3; const Axis: TD3Axis;
  const E: TD3MapEntity): TD3Fx;
var
  Decl: TD3FxDecl;
  Key, Who: String;
  I: Integer;
  A: TD3FxAction;
begin
  Result := nil;
  if DeclName = '' then
    Exit;
  Decl := FxDecl(DeclName);
  if E <> nil then
    Who := E.Name
  else
    Who := '';
  if Decl = nil then
  begin
    Key := 'fx ' + LowerCase(DeclName);
    if FUnsupported.IndexOf(Key) < 0 then
    begin
      FUnsupported.Add(Key);
      WritelnWarning('Doom3World', 'FX "%s" not found (%s)', [DeclName, Who]);
    end;
    Exit;
  end;
  Result := TD3Fx.Create;
  Result.Decl := Decl;
  Result.Entity := E;
  Result.Origin := Origin;
  Result.Axis := Axis;
  Result.Start := FTime;
  SetLength(Result.Actions, Decl.Actions.Count);
  for I := 0 to Decl.Actions.Count - 1 do
  begin
    A := Decl.Actions[I];
    Result.Actions[I].Delay := A.Delay;
    if A.RandomMax > A.RandomMin then
      Result.Actions[I].Delay := A.Delay + A.RandomMin + Random * (A.RandomMax - A.RandomMin);
  end;
  FFx.Add(Result);
  WritelnLog('Doom3World', 'FX %s started (%s, %d actions)', [Decl.Name, Who, Decl.Actions.Count]);
end;

procedure TD3Game.StartFxAction(const Fx: TD3Fx; const Index: Integer);
var
  HitDist, DecalSize: Single;
  HitNormal: TVector3;
  A: TD3FxAction;
  Pos: TVector3;
  Light: TCastlePointLight;
begin
  A := Fx.Decl.Actions[Index];
  Pos := Fx.Origin + AxisToWorld(Fx.Axis, A.Offset);
  case A.Kind of
    fxLight:
      begin
        Light := TCastlePointLight.Create(nil);
        Light.Translation := D3ToCge(Pos);
        Light.Color := A.LightColor;
        Light.Radius := Max(1, A.LightRadius);
        if A.FadeIn > 0 then
          Light.Intensity := 0
        else
          Light.Intensity := 1;
        Light.CastShadows := False;
        { a light volume like the map's (its shader's images), or every
          shape it reaches links a new shader program }
        if FMap.DynamicLightVolume(Light, Pos, Max(1, A.LightRadius), FMap.PointLightProfile(A.Data)) then
          FMap.SetDynamicLightImages(Light, A.Data);
        { its shader's color with A.LightColor as parm0..2 }
        FMap.SetDynamicLightColor(Light, A.LightColor, Light.Intensity);
        FMap.Add(Light);
        Fx.Actions[Index].Light := Light;
      end;
    fxModel:
      Fx.Actions[Index].Emitter := AddEmitter(A.Data, Pos, Fx.Axis, A.Duration <= 0, Fx.Decl.Name);
    fxParticle:
      Fx.Actions[Index].Emitter := AddEmitter(A.Data, Pos, Fx.Axis, True, Fx.Decl.Name);
    fxSound:
      PlaySoundAt(A.Data, D3ToCge(Pos));
    fxDecal:
      begin
        { idEntityFx::Run FX_DECAL: the decal projected down (along
          gravity) from the action's origin onto the floor }
        if WorldHit(D3ToCge(Pos) + Vector3(0, 1, 0), Vector3(0, -1, 0), 65, HitDist, HitNormal) then
        begin
          if A.Size > 0 then
            DecalSize := A.Size
          else
            DecalSize := 8;
          AddDecal(A.Data, CgeToD3(D3ToCge(Pos) + Vector3(0, 1 - HitDist, 0)), CgeToD3(HitNormal), DecalSize);
        end;
      end;
    fxShake:
      { idEntityFx's FX_SHAKE: a kick of the players within its distance
        (along the FX's offset: none for the retail ones) and a radius push
        of its impulse }
      if (A.ShakeParms[4] <> 0) and (A.ShakeParms[2] > 0) then
        PushMoveablesInRadius(D3ToCge(Pos), A.ShakeParms[2], A.ShakeParms[4]);
    else
      if A.Data <> '' then
        Unsupported('fx model ' + A.Data + ' (' + Fx.Decl.Name + ')');
  end;
end;

procedure TD3Game.EndFxAction(const Fx: TD3Fx; const Index: Integer);
begin
  FreeAndNil(Fx.Actions[Index].Light);
  if Fx.Actions[Index].Emitter <> nil then
  begin
    { the action lets go of its emitter (kept until now: FxEmitterStarted) }
    Fx.Actions[Index].Emitter.Persistent := False;
    { the model goes at once, a one-shot particle finishes by itself }
    if (Fx.Decl.Actions[Index].Kind = fxModel) and (Fx.Decl.Actions[Index].Duration > 0) then
      FEmitters.Remove(Fx.Actions[Index].Emitter);
    Fx.Actions[Index].Emitter := nil;
  end;
end;

procedure TD3Game.PostFxEntity(const E: TD3MapEntity; const Time: Single; const Clear: Boolean);
var
  T: TD3FxEntityTimer;
begin
  T.Time := Time;
  T.Entity := E;
  T.Clear := Clear;
  FFxTimers.Add(T);
end;

procedure TD3Game.UpdateFxEntities;
var
  I: Integer;
  T: TD3FxEntityTimer;
  Due: array of TD3FxEntityTimer;
  Restart: Single;
begin
  { the ones due now, out of the list first: what they post waits for the
    next frame }
  Due := nil;
  for I := FFxTimers.Count - 1 downto 0 do
    if FTime >= FFxTimers[I].Time then
    begin
      SetLength(Due, Length(Due) + 1);
      Due[High(Due)] := FFxTimers[I];
      FFxTimers.Delete(I);
    end;
  for I := High(Due) downto 0 do
  begin
    T := Due[I];
    if not T.Clear then
    begin
      Activate(T.Entity);
      Continue;
    end;
    { idEntityFx::Event_ClearFx }
    if T.Entity.BoolValue('test') then
      PostFxEntity(T.Entity, FTime, False)
    else
    begin
      Restart := T.Entity.FloatValue('restart', 0);
      if Restart <> 0 then
        PostFxEntity(T.Entity, FTime + Restart * Random, False)
      else
      if not T.Entity.BoolValue('triggered') then
      begin
        FFxGone.Add(LowerCase(T.Entity.Name));
        FRemovedNames.Add(LowerCase(T.Entity.Name));
      end;
    end;
  end;
end;

procedure TD3Game.RemoveFx(const Index: Integer);
var
  F: TD3Fx;
  I: Integer;
begin
  F := FFx[Index];
  for I := 0 to High(F.Actions) do
    if F.Actions[I].Started and not F.Actions[I].Done then
      EndFxAction(F, I);
  FFx.Delete(Index);
end;

procedure TD3Game.UpdateParticles;
var
  ViewAxis: TD3Axis;
  I, K: Integer;
  Em: TD3ParticleEmitter;
  F: TD3Fx;
  A: TD3FxAction;
  St: ^TD3FxActionState;
  T: TCastleTransform;
  AllDone, Ended: Boolean;
  Elapsed, Intensity: Single;
  Area: Integer;
begin
  ViewAxis := PlayerViewAxis;
  UpdateMd5ParticleDeforms;
  FDecals.Update(FTime);

  { FX actions }
  for I := FFx.Count - 1 downto 0 do
  begin
    F := FFx[I];
    if F.Entity <> nil then
    begin
      T := TransformOf(F.Entity.Name);
      if T <> nil then
        F.Origin := CgeToD3(T.WorldTranslation);
    end;
    AllDone := True;
    for K := 0 to High(F.Actions) do
    begin
      A := F.Decl.Actions[K];
      St := @F.Actions[K];
      if St^.Done then
        Continue;
      AllDone := False;
      if not St^.Started then
      begin
        if FTime < F.Start + St^.Delay then
          Continue;
        St^.Started := True;
        St^.ActionStart := FTime;
        StartFxAction(F, K);
      end;
      Elapsed := FTime - St^.ActionStart;
      if St^.Light <> nil then
      begin
        { idEntityFx: the light fades in, and out at the end }
        Intensity := 1;
        if (A.FadeIn > 0) and (Elapsed < A.FadeIn) then
          Intensity := Elapsed / A.FadeIn;
        if (A.FadeOut > 0) and (A.Duration > 0) and (A.Duration - Elapsed < A.FadeOut) then
          Intensity := Min(Intensity, Max(0, (A.Duration - Elapsed) / A.FadeOut));
        FMap.SetDynamicLightColor(St^.Light, A.LightColor, Intensity);
        if A.TrackOrigin then
        begin
          St^.Light.Translation := D3ToCge(F.Origin + AxisToWorld(F.Axis, A.Offset));
          FMap.MoveDynamicLightVolume(St^.Light, F.Origin + AxisToWorld(F.Axis, A.Offset),
            Max(1, A.LightRadius));
        end;
      end;
      { the emitter stays while the action points at it: a model whose
        particle has a set number of cycles is finished before the
        action's duration is over; freed then, the action's end removed
        whatever emitter had its address by that time (a projectile's
        trail, an emitter entity's: their owners then wrote into freed
        memory) }
      if St^.Emitter <> nil then
        St^.Emitter.Persistent := True;
      if (St^.Emitter <> nil) and A.TrackOrigin then
        St^.Emitter.Origin := F.Origin + AxisToWorld(F.Axis, A.Offset);
      if A.Duration > 0 then
        Ended := Elapsed >= A.Duration
      else
      if A.Kind in [fxModel, fxParticle] then
        Ended := (St^.Emitter = nil) or St^.Emitter.Finished(FTime)
      else
        Ended := True;
      if Ended then
      begin
        EndFxAction(F, K);
        if A.Restart <> 0 then
        begin
          { plays again }
          St^.Started := False;
          St^.Delay := FTime - F.Start;
        end else
          St^.Done := True;
      end;
    end;
    if AllDone then
      RemoveFx(I);
  end;

  { the emitters }
  for I := FEmitters.Count - 1 downto 0 do
  begin
    Em := FEmitters[I];
    if not Em.Enabled then
      Continue;
    { in an area portal visibility hides: not drawn nor rebuilt (Doom 3
      updates particles only when drawn; ours come from the game time, so
      nothing is lost) }
    Area := FMap.AreaAt(D3ToCge(Em.Origin));
    if (FMap.Portals <> nil) and (Area >= 0) and (Area <= High(FMap.Portals.AreaVisible)) and
       not FMap.Portals.AreaVisible[Area] then
    begin
      if Em.Scene <> nil then
        Em.Scene.Exists := False;
      if Em.Finished(FTime) and not Em.Persistent then
        FEmitters.Delete(I);
      Continue;
    end;
    { g_stopTime: the particles stand still too (they jump on after it) }
    if ScriptsPaused then
    begin
      if ParticlePauseTime < 0 then
        ParticlePauseTime := FTime;
      Em.Update(ParticlePauseTime, ViewAxis);
      Continue;
    end;
    ParticlePauseTime := -1;
    Em.Update(FTime, ViewAxis);
    if Em.Finished(FTime) and not Em.Persistent then
      FEmitters.Delete(I);
  end;
end;

procedure TD3Game.UpdateTrail(const P: TD3Projectile);
begin
  if P.Trail = nil then
    Exit;
  P.Trail.Origin := CgeToD3(P.Position);
  if not P.Velocity.IsZero then
    P.Trail.Axis := AxisFromDirection(CgeToD3(P.Velocity));
end;

procedure TD3Game.AlertAI(const Handle: Integer);
begin
  FAlertFrame := FFrameNum + 1;
  FAlertHandle := Handle;
end;

function TD3Game.InPlayerPvs(const Pos: TVector3): Boolean;
var
  Area: Integer;
begin
  if not FPvsValid then
    Exit(True);
  Area := FMap.AreaAt(Pos + Vector3(0, 16, 0));
  Result := (Area < 0) or (Area > High(FPvs)) or FPvs[Area];
end;

function TD3Game.AlertEntity: Integer;
begin
  if (FAlertHandle <> 0) and (FAlertFrame >= FFrameNum) then
    Result := FAlertHandle
  else
    Result := 0;
end;

procedure TD3Game.ExplodeParticles(const P: TD3Projectile; const HitWorld: Boolean; const Normal: TVector3);
var
  Axis: TD3Axis;
  F: TD3FadingLight;
begin
  { idProjectile::Explode alerts the AI (the owner made the noise) }
  if P.FromPlayer then
    AlertAI(PlayerHandle);
  { idProjectile::Explode: the particles face the surface hit, else back
    along the flight }
  if HitWorld and not Normal.IsZero then
    Axis := AxisFromDirection(CgeToD3(Normal))
  else
    Axis := AxisFromDirection(-CgeToD3(P.Velocity));
  { the flying light goes, the explosion's light comes (and fades) }
  FreeAndNil(P.Light);
  if P.ExplodeLightRadius > 0 then
  begin
    F := TD3FadingLight.Create;
    F.Color := P.ExplodeLightColor;
    F.Start := FTime;
    F.FadeTime := P.ExplodeLightFade;
    F.Light := NewProjectileLight(P.ExplodeLightShader, P.ExplodeLightColor, P.ExplodeLightRadius,
      CgeToD3(P.Position));
    FFadingLights.Add(F);
    if FFadingLights.Count <= 3 then
      WritelnLog('Doom3World', 'Explosion light of %s (%s, radius %.0f, fades in %.2f s)',
        [P.DefName, P.ExplodeLightShader, P.ExplodeLightRadius, P.ExplodeLightFade]);
  end;
  if P.DetonateModel <> '' then
    EmitSmoke(P.DetonateModel, P.Owner + ' model_detonate', P.Position, Axis);
  if P.DetonateSmoke <> '' then
    EmitSmoke(P.DetonateSmoke, P.Owner + ' smoke_detonate', P.Position, Axis);
  { idProjectile::AddDefaultDamageEffect: mtr_detonate projected on the
    surface hit, decal_size wide }
  if HitWorld and (P.DetonateDecal <> '') then
    AddDecal(P.DetonateDecal, CgeToD3(P.Position), CgeToD3(Normal), P.DecalSize);
end;

function TD3Game.GuiWithinReach: Boolean;
var
  S: TD3GuiSurface;
  Eye: TVector3;
begin
  if FMap.GuiSurfaces = nil then
    Exit(False);
  { the focus needs an interactive GUI within GuiFocusDistance: without
    one near, no world ray every frame (most of a big map) }
  Eye := FPlayerEye;
  { the surfaces' boxes are looked at again when the eye moved, or a
    quarter of a second later (a map has hundreds of GUI surfaces) }
  if (FTime >= FGuiReachTime) and (FTime - FGuiReachTime < 0.25) and
     (PointsDistanceSqr(Eye, FGuiReachEye) < Sqr(8)) then
    Exit(FGuiReach);
  FGuiReachTime := FTime;
  FGuiReachEye := Eye;
  FGuiReach := True;
  for S in FMap.GuiSurfaces do
    if (S.Scene <> nil) and S.Gui.Interactive and not S.Scene.WorldBoundingBox.IsEmpty and
       (S.Scene.WorldBoundingBox.PointDistanceSqr(Eye) <= Sqr(GuiFocusDistance + 16 + 8)) then
      Exit(True);
  FGuiReach := False;
  Result := False;
end;

procedure TD3Game.UpdateGuiFocus;
var
  Hit: TRayCollision;
  Shape: TShape;
  Tex: TAbstractTextureNode;
  S: TD3GuiSurface;
  TC: TVector2;
  Down: Boolean;
  E: TD3MapEntity;
  B: TD3BrushEntity;
  TraceDist: Single;
begin
  { idPlayer::UpdateFocus: the view ray within 80 units on an interactive
    GUI surface; the cursor goes where it hits, through the surface's
    texture coordinates (GuiTrace) }
  S := nil;
  if (FMap <> nil) and not PlayerDead and not PlayerViewDir.IsZero and GuiWithinReach then
  begin
    { only what is nearer than the GUI matters }
    Hit := MapRayCollision(FPlayerEye, PlayerViewDir.Normalize, GuiFocusDistance + 16);
    try
      { the GUI surfaces' own triangles (their entities collide and are
        picked with their clip models), unless something nearer than the
        GUI (by more than its clip model's few units) is in the way }
      if FMap.GuiTrace(FPlayerEye, PlayerViewDir.Normalize, GuiFocusDistance, S, TC, TraceDist) and
         ((Hit = nil) or (Hit.Count = 0) or (Hit.Distance + 8 >= TraceDist)) then
      begin
        if not S.Gui.Interactive then
          S := nil
        else
        begin
          B := FMap.FindBrush(S.EntityName);
          if (B <> nil) and B.Hidden then
            S := nil;
        end;
        if S <> nil then
          S.Gui.SetCursor(Clamped(TC.X * GuiWidth, 0, GuiWidth), Clamped((1 - TC.Y) * GuiHeight, 0, GuiHeight));
      end else
      S := nil;
      if (S = nil) and (Hit <> nil) and (Hit.Count > 0) and (Hit.Distance <= GuiFocusDistance) and
         (Hit[0].Triangle <> nil) and (Hit[0].Triangle^.InternalShape is TShape) then
      begin
        Shape := TShape(Hit[0].Triangle^.InternalShape);
        { GuiAppearance: the GUI image is the unlit material's emissive
          texture }
        Tex := nil;
        if (Shape.Node <> nil) and (Shape.Node.Appearance <> nil) then
        begin
          Tex := Shape.Node.Appearance.Texture;
          if (Tex = nil) and (Shape.Node.Appearance.Material is TUnlitMaterialNode) then
            Tex := TUnlitMaterialNode(Shape.Node.Appearance.Material).EmissiveTexture;
        end;
        if (Tex is TImageTextureNode) and (TImageTextureNode(Tex).FdUrl.Count > 0) then
          S := FMap.GuiSurfaceOf(TImageTextureNode(Tex).FdUrl.Items[0]);
        if (S <> nil) and S.Gui.Interactive then
        begin
          { a hidden entity's GUI can't be used }
          B := FMap.FindBrush(S.EntityName);
          if (B <> nil) and B.Hidden then
            S := nil;
        end else
          S := nil;
        if S <> nil then
        begin
          { the triangle's texture coordinates at the hit (the point is in
            world space, the triangle in the scene's) }
          TC := Hit[0].Triangle^.ITexCoord2D(Hit[0].Item.WorldToLocal(Hit[0].Point));
          { Doom 3's t goes down the GUI (our v = 1 - t) }
          S.Gui.SetCursor(Clamped(TC.X * GuiWidth, 0, GuiWidth), Clamped((1 - TC.Y) * GuiHeight, 0, GuiHeight));
        end;
      end;
    finally
      FreeAndNil(Hit);
    end;
  end;
  if S <> FGuiFocus then
  begin
    if FGuiFocus <> nil then
      FGuiFocus.Gui.ClearCursor;
    FGuiFocus := S;
    FGuiAttackDown := False;
    if S <> nil then
      WritelnLog('Doom3World', 'GUI focus: %s (%s)', [S.Gui.Name, S.EntityName])
    else
      WritelnLog('Doom3World', 'GUI focus lost');
  end;
  if FGuiFocus = nil then
    Exit;
  { the attack button clicks (idPlayer::Weapon_GUI) }
  Down := (Attack or (FAttackPulse > 0)) and not PlayerDead;
  if Down and not FGuiAttackDown then
  begin
    Inc(FGuiClicks);
    E := FindEntity(FGuiFocus.EntityName);
    if FGuiFocus.Gui.Click then
      WritelnLog('Doom3World', 'GUI %s (%s): click at %d %d', [FGuiFocus.Gui.Name, FGuiFocus.EntityName,
        Round(FGuiFocus.Gui.CursorX), Round(FGuiFocus.Gui.CursorY)])
    else
      WritelnLog('Doom3World', 'GUI %s (%s): click at %d %d (no onAction there)', [FGuiFocus.Gui.Name,
        FGuiFocus.EntityName, Round(FGuiFocus.Gui.CursorX), Round(FGuiFocus.Gui.CursorY)]);
    FAttackPulse := 0;
    if E = nil then
      ;
  end else
  if not Down and FGuiAttackDown then
    FGuiFocus.Gui.ClickRelease;
  FGuiAttackDown := Down;
end;

procedure TD3Game.UpdateGuiCommands;
var
  S: TD3GuiSurface;
  Cmd: String;
begin
  if FMap = nil then
    Exit;
  for S in FMap.GuiSurfaces do
  begin
    Cmd := S.Gui.TakeCmd;
    if Cmd <> '' then
      HandleGuiCommands(S, Cmd);
  end;
end;

procedure TD3Game.HandleGuiCommands(const S: TD3GuiSurface; const Cmd: String);
var
  E, Other: TD3MapEntity;
  Part: String;
  Words: TStringArray;
  B: TD3BrushEntity;
  T: TCastleTransform;
  Pos: TVector3;
begin
  { idEntity::HandleGuiCommands: "activate [entity] ; runScript f ; play
    sound ; setkeyval ent key val ; setshaderparm n v ; print ..." }
  E := FindEntity(S.EntityName);
  WritelnLog('Doom3World', 'GUI %s (%s): "%s"', [S.Gui.Name, S.EntityName, Cmd]);
  for Part in Cmd.Split([';']) do
  begin
    Words := Trim(Part).Split([' ', #9], TStringSplitOptions.ExcludeEmpty);
    if Length(Words) = 0 then
      Continue;
    case LowerCase(Words[0]) of
      'activate':
        begin
          if Length(Words) > 1 then
          begin
            Other := FindEntity(Words[1]);
            if Other <> nil then
              Activate(Other)
            else
              WritelnWarning('Doom3World', 'GUI %s: activate: no entity "%s"', [S.Gui.Name, Words[1]]);
          end else
          if E <> nil then
            ActivateTargetsNow(E);
        end;
      'runscript':
        if Length(Words) > 1 then
          CallScript(Words[1], 'GUI ' + S.Gui.Name);
      'play':
        if Length(Words) > 1 then
        begin
          Pos := FPlayerEye;
          T := nil;
          if E <> nil then
            T := TransformOf(E.Name);
          if T <> nil then
            Pos := T.WorldTranslation;
          PlaySoundAt(Words[1], Pos);
        end;
      'setkeyval':
        if Length(Words) > 3 then
        begin
          Other := FindEntity(Words[1]);
          { gui_ keys reach the entity's GUIs (like target_setkeyval) }
          if (Other <> nil) and (Copy(LowerCase(Words[2]), 1, 4) = 'gui_') then
            FMap.SetGuiParm(Other, Words[2], Words[3])
          else
          if Other <> nil then
            Other.SetValue(Words[2], Words[3]);
        end;
      'setshaderparm':
        if (Length(Words) > 2) and (E <> nil) then
        begin
          B := FMap.FindBrush(E.Name);
          if (B <> nil) and (B.Parms <> nil) and (StrToIntDef(Words[1], -1) >= 0) and (StrToIntDef(Words[1], -1) <= 11) then
            B.Parms.Parms[StrToIntDef(Words[1], 0)] := StrToFloatDef(Words[2], 0, DefaultFormatSettings);
        end;
      'print':
        WritelnLog('Doom3World', 'GUI %s print: %s', [S.Gui.Name, Trim(Copy(Trim(Part), 6, MaxInt))]);
      'close':
        ;
      'changefloor':
        { idElevator::HandleSingleGuiCommand: the GUI's entity, else its targets }
        if Length(Words) > 1 then
        begin
          if (E <> nil) and (ElevatorOf(E) <> nil) then
            ElevatorChangeFloor(ElevatorOf(E), StrToIntDef(Words[1], 0))
          else
          if E <> nil then
            for Other in TargetsOf(E) do
              if ElevatorOf(Other) <> nil then
              begin
                ElevatorChangeFloor(ElevatorOf(Other), StrToIntDef(Words[1], 0));
                Break;
              end;
        end;
      else
        Unsupported('GUI command "' + Words[0] + '" (' + S.Gui.Name + ')');
    end;
  end;
end;

{ Player information (roadmap 5f) ------------------------------------------- }

procedure TD3Game.PlayPdaSound(const ShaderName: String);
var
  Snd: TCastleSound;
  T: TCastleTransform;
  Source: TCastleSoundSource;
begin
  { idPlayer's SND_CHANNEL_PDA: one sound at a time, stoppable }
  StopPdaSound;
  Snd := SoundFromShader(ShaderName);
  if Snd = nil then
    Exit;
  T := TCastleTransform.Create(nil);
  T.Translation := FPlayerEye;
  FMap.Add(T);
  FSoundTransforms.Add(T);
  Source := TCastleSoundSource.Create(T);
  Source.Spatial := False;
  T.AddBehavior(Source);
  FPdaPlaying := TCastlePlayingSoundSource.Create(nil);
  FPdaPlaying.Sound := Snd;
  Source.Play(FPdaPlaying);
  WritelnLog('Doom3World', 'PDA sound %s', [ShaderName]);
end;

procedure TD3Game.StopPdaSound;
begin
  if FPdaPlaying <> nil then
  begin
    FPdaPlaying.Stop;
    FreeAndNil(FPdaPlaying);
  end;
end;

procedure TD3Game.PlayPdaAudio(const OtherPda: Boolean; const PdaRow, AudioIndex: Integer);
var
  Pda: TD3PdaDecl;
  Audio: TD3AudioDecl;
  J: Integer;
begin
  J := 0;
  if PdaRow > 0 then
    J := FPdas.Count - PdaRow;
  if (J < 0) or (J >= FPdas.Count) then
    Exit;
  Pda := PdaDecl(FPdas[J]);
  if (Pda = nil) or (AudioIndex < 0) or (AudioIndex >= Pda.Audios.Count) then
    Exit;
  Audio := AudioDecl(Pda.Audios[AudioIndex]);
  if Audio = nil then
    Exit;
  WritelnLog('Doom3World', 'PDA audio log %s (%s)', [Audio.Name, Audio.Audio]);
  PlayPdaSound(Audio.Audio);
end;

procedure TD3Game.UpdatePvs(const Eye: TVector3);
const
  PvsInterval = 0.25;
  { computed again when the eye moved this far }
  PvsMove = 32;
var
  Area: Integer;
begin
  if (FMap.Portals = nil) or (FPvsValid and (FTime - FPvsTime < PvsInterval) and (FTime >= FPvsTime)) then
    Exit;
  FPvsTime := FTime;
  { the doors open and close: the connected areas every time }
  Area := FMap.AreaAt(Eye);
  if (Area >= 0) and DormantConnected then
    FMap.Portals.ConnectedAreas(Area, FConnected);
  { the set is of the map's geometry (closed doors don't count), so it
    only changes with the eye: the flood through the portals takes 20 to
    60 ms in an open map (game/commoutside) }
  if FPvsValid and (PointsDistanceSqr(Eye, FPvsEye) < Sqr(PvsMove)) then
    Exit;
  { in the same area: once a second is enough (monsters go dormant 3 s
    after they left the set) }
  if FPvsValid and (FMap.AreaAt(Eye) = FPvsArea) and (FTime >= FPvsFull) and (FTime - FPvsFull < 1) then
    Exit;
  Area := FMap.AreaAt(Eye);
  { outside every area (noclip in a wall): keep the last one }
  if Area < 0 then
    Exit;
  { the portals are in CGE coordinates, like Eye (CgeToD3( Eye ) was
    passed here: a set seen from somewhere else) }
  FMap.Portals.ComputeAround(Eye, Area, FPvs);
  FPvsValid := True;
  FPvsEye := Eye;
  FPvsArea := Area;
  FPvsFull := FTime;
end;

function TD3Game.CheckDormant(const ME: TD3ModelEntity): Boolean;
const
  { idEntity's DELAY_DORMANT_TIME }
  DormantDelay = 3;
var
  Area: Integer;
  InPvs, Connected, FirstCheck: Boolean;
begin
  Result := False;
  if (ME <> nil) and (ME.DormantKeys = 0) then
  begin
    if ME.Entity.BoolValue('neverdormant') or ME.Entity.BoolValue('cinematic') then
      ME.DormantKeys := 2
    else
      ME.DormantKeys := 1;
  end;
  if (ME <> nil) and FPvsValid and DormancyEnabled and not ME.NeverDormant and
     (ME.Holder.Exists or (ME.DiedIntoModel and not ME.Hidden)) and (ME.DormantKeys = 1) then
  begin
    Area := FMap.AreaAt(ME.Holder.WorldTranslation + Vector3(0, 16, 0));
    InPvs := (Area < 0) or (Area > High(FPvs)) or FPvs[Area];
    if DormantConnected then
    begin
      { idEntity::DoDormantTests; outside every area, or no connected
        areas known yet: connected }
      Connected := (Area < 0) or (Area > High(FConnected)) or FConnected[Area];
      { idEntity::Spawn: "go dormant within 100ms so that when the map
        starts most monsters are dormant" (delta1's lost soul, crushed by
        the reactor ring at 0.5 s, stays in state_Killed) }
      if not ME.ClosedOffSpawned then
      begin
        ME.ClosedOffSpawned := True;
        ME.ClosedOffSpawnTime := FTime;
        ME.ClosedOff := True;
        ME.ClosedOffStart := FTime - DormantDelay + 0.1;
      end;
      { it thinks its first frames: Doom 3's 0.1 s are 6 game tics, in
        which state_Begin's animState( "Torso_Idle" ) starts the idle it
        then stands in, dormant (monorail's commando 19, view 22); the
        first frames after a load are long, so 0.1 s of game time can be
        one frame here. Env CD3_SPAWN_THINK_FRAMES (6; 1 as before) }
      { frames, not calls: it is checked more than once a frame }
      if (ME.SpawnChecks = 0) or (FTime <> ME.SpawnCheckTime) then
      begin
        Inc(ME.SpawnChecks);
        ME.SpawnCheckTime := FTime;
      end;
      FirstCheck := (FTime = ME.ClosedOffSpawnTime) or (ME.SpawnChecks <= SpawnThinkFrames);
      if FirstCheck then
        Result := False
      else
      if not Connected then
      begin
        { just closed off: not dormant yet }
        if not ME.ClosedOff then
        begin
          ME.ClosedOff := True;
          ME.ClosedOffStart := FTime;
        end;
        Result := FTime - ME.ClosedOffStart >= DormantDelay;
      end else
      if not ME.Awakened and not InPvs then
        { never awake: the more precise PVS check, dormant until then }
        Result := True
      else
      begin
        { awake, and dormant from now on only when closed off }
        ME.ClosedOff := False;
        ME.Awakened := True;
        ME.LastInPvs := FTime;
      end;
    end else
    if InPvs then
    begin
      ME.LastInPvs := FTime;
      ME.Awakened := True;
    end else
      Result := FTime - ME.LastInPvs > DormantDelay;
  end else
  if (ME <> nil) and FPvsValid then
    ME.Awakened := True;
  { held by the grabber (a ragdoll in Doom 3): it does nothing }
  if (ME <> nil) and (FGrabbedMonster <> nil) and (FGrabbedMonster.Model = ME) then
    Result := True;
  if ME <> nil then
  begin
    if Result and not ME.Dormant then
      Inc(FDormantCount)
    else
    if ME.Dormant and not Result then
      Dec(FDormantCount);
    ME.Dormant := Result;
  end;
end;

function TD3Game.DormancyInfo(const ME: TD3ModelEntity): String;
var
  Area: Integer;
begin
  Area := FMap.AreaAt(ME.Holder.WorldTranslation + Vector3(0, 16, 0));
  Result := Format('at %.2f s: area %d', [FTime, Area]);
  if (Area >= 0) and (Area <= High(FConnected)) then
    Result := Result + BoolToStr(FConnected[Area], ', connected', ', closed off');
  if ME.ClosedOff then
    Result := Result + Format(' for %.2f s', [FTime - ME.ClosedOffStart]);
  if (Area >= 0) and (Area <= High(FPvs)) then
    Result := Result + BoolToStr(FPvs[Area], ', in the PVS', ', out of the PVS');
  Result := Result + BoolToStr(ME.Awakened, ', awake once', ', never awake') +
    BoolToStr(ME.Dormant, ', dormant', '');
end;

procedure TD3Game.DormancyReport(const Name: String);
var
  Mon: TD3Monster;
  ME: TD3ModelEntity;
  Mover: TD3Mover;
  Area, P, Q: Integer;
  Test: Doom3Portals.TD3BoolArray;
  Names, Owner: String;
  Saved: Doom3Portals.TD3BoolArray;
  Closed: Integer;
  Parent, Queue: array of Integer;
  Head, Cur: Integer;
begin
  ME := nil;
  for Mon in FMonsters do
    if SameText(Mon.Model.Entity.Name, Name) then
      ME := Mon.Model;
  if ME = nil then
  begin
    WritelnLog('Doom3World', 'Dormancy: no monster "%s"', [Name]);
    Exit;
  end;
  WritelnLog('Doom3World', 'Dormancy of %s: %s (the player in area %d)', [Name, DormancyInfo(ME), FPvsArea]);
  if (FMap.Portals = nil) or (FPvsArea < 0) then
    Exit;
  Area := FMap.AreaAt(ME.Holder.WorldTranslation + Vector3(0, 16, 0));
  if (Area < 0) or (Area > High(FConnected)) or FConnected[Area] then
    Exit;
  Names := '';
  Test := nil;
  for P := 0 to FMap.Portals.PortalCount - 1 do
    if FMap.Portals.PortalClosed[P] then
    begin
      FMap.Portals.PortalClosed[P] := False;
      FMap.Portals.ConnectedAreas(FPvsArea, Test);
      FMap.Portals.PortalClosed[P] := True;
      if (Area <= High(Test)) and Test[Area] then
      begin
        Owner := 'a func_portal';
        for Mover in FMovers do
          for Q in Mover.Portals do
            if Q = P then
              Owner := Mover.Brush.Entity.Name;
        Names := Names + Format(' %s (portal %d)', [Owner, P]);
      end;
    end;
  if Names = '' then
  begin
    SetLength(Saved, FMap.Portals.PortalCount);
    for P := 0 to FMap.Portals.PortalCount - 1 do
    begin
      Saved[P] := FMap.Portals.PortalClosed[P];
      FMap.Portals.PortalClosed[P] := False;
    end;
    FMap.Portals.ConnectedAreas(FPvsArea, Test);
    for P := 0 to High(Saved) do
      FMap.Portals.PortalClosed[P] := Saved[P];
    Closed := 0;
    for P := 0 to High(Saved) do
      if Saved[P] then
        Inc(Closed);
    WritelnLog('Doom3World', 'Dormancy of %s: no single closed portal cuts it off (%d closed; all open: %s)',
      [Name, Closed, BoolToStr((Area <= High(Test)) and Test[Area], 'connected', 'still not connected')]);
    { the shortest way through the portals, its closed ones }
    SetLength(Parent, FMap.Portals.AreaCount);
    for P := 0 to High(Parent) do
      Parent[P] := -2;
    Parent[FPvsArea] := -1;
    Queue := [FPvsArea];
    Head := 0;
    while (Head < Length(Queue)) and (Parent[Area] = -2) do
    begin
      Cur := Queue[Head];
      Inc(Head);
      for P := 0 to FMap.Portals.PortalCount - 1 do
        for Q := 0 to 1 do
          if (FMap.Portals.PortalArea(P, Q) = Cur) and (Parent[FMap.Portals.PortalArea(P, 1 - Q)] = -2) then
          begin
            Parent[FMap.Portals.PortalArea(P, 1 - Q)] := P;
            Queue := Concat(Queue, [FMap.Portals.PortalArea(P, 1 - Q)]);
          end;
    end;
    Names := '';
    Cur := Area;
    while (Cur >= 0) and (Parent[Cur] >= 0) do
    begin
      P := Parent[Cur];
      if Saved[P] then
      begin
        Owner := 'a func_portal';
        for Mover in FMovers do
          for Q in Mover.Portals do
            if Q = P then
              Owner := Mover.Brush.Entity.Name;
        Names := Names + Format(' %s (portal %d, areas %d-%d)', [Owner, P,
          FMap.Portals.PortalArea(P, 0), FMap.Portals.PortalArea(P, 1)]);
      end;
      if FMap.Portals.PortalArea(P, 0) = Cur then
        Cur := FMap.Portals.PortalArea(P, 1)
      else
        Cur := FMap.Portals.PortalArea(P, 0);
    end;
    WritelnLog('Doom3World', 'Dormancy of %s: closed on the shortest way:%s', [Name, Names]);
  end
  else
    WritelnLog('Doom3World', 'Dormancy of %s: opening one of these would connect it:%s', [Name, Names]);
end;

function TD3Game.EndLevelGoal(out Goal: TVector3; out GoalName: String): Boolean;
var
  E, EndLevel: TD3MapEntity;
  T: TD3Trigger;
  Wanted: TStringList;
  Depth: Integer;
  Added: Boolean;
  FloorDist: Single;
  Target: TD3MapEntity;
begin
  Result := False;
  EndLevel := nil;
  if FMap.MapFile = nil then
    Exit;
  for E in FMap.MapFile.Entities do
    if SameText(E.ClassName_, 'target_endlevel') then
    begin
      EndLevel := E;
      Break;
    end;
  if EndLevel = nil then
    Exit;
  Goal := EndLevel.Origin;
  GoalName := EndLevel.Name;
  Result := True;
  { the entities that fire it, up to 4 relays back }
  Wanted := TStringList.Create;
  try
    Wanted.CaseSensitive := False;
    Wanted.Add(EndLevel.Name);
    for Depth := 1 to 4 do
    begin
      Added := False;
      for E in FMap.MapFile.Entities do
        if Wanted.IndexOf(E.Name) < 0 then
          for Target in TargetsOf(E) do
            if Wanted.IndexOf(Target.Name) >= 0 then
            begin
              Wanted.Add(E.Name);
              Added := True;
              Break;
            end;
      { the first touch trigger among them }
      for T in FTriggers do
        if (Wanted.IndexOf(T.Entity.Name) >= 0) and not T.NoTouch and not T.Flashlight and
           ((T.EntityName = '') or (T.EntityName = 'player1')) then
        begin
          Goal := CgeToD3(T.TouchGoal);
          GoalName := T.Entity.Name;
          Exit;
        end;
      if not Added then
        Break;
    end;
    { no touch trigger ends the level: the player uses a GUI (an exit
      elevator's panel: delta1). The route ends at that entity, on the
      floor, not at the target_endlevel's own place: a point entity put
      anywhere, and a route flying up to it passed over the triggers a
      player walks through on the way (delta1's trigger_once_80). }
    for Depth := 1 to Wanted.Count - 1 do
    begin
      E := FindEntity(Wanted[Depth]);
      if (E <> nil) and (E.Value('gui') <> '') then
      begin
        Goal := E.Origin;
        Break;
      end;
    end;
    if MapRayDown(D3ToCge(Goal + Vector3(0, 0, 8)), 264, FloorDist) then
      Goal.Z := Goal.Z + 8 - FloorDist;
  finally
    Wanted.Free;
  end;
end;

function TD3Game.PlayerRoute(const From, Goal: TVector3; out Points: TD3PointArray;
  out Gap: Single; out AreaCount: Integer): Boolean;
const
  AllFlags = $7FFFFFFF;
var
  N, A, R, B, I, J, FromArea, ToArea, BestA, BestB: Integer;
  Fwd, Back: array of Boolean;
  Queue: array of Integer;
  Head: Integer;
  FwdPts, BackPts: TD3PointArray;
  FwdArea, BackArea: array of Integer;
  D, Best: Single;
  Path: TD3AasPath;

  procedure AddPath(const P: TD3AasPath);
  var
    K: Integer;
  begin
    for K := 0 to High(P) do
    begin
      Points := Concat(Points, [FAas.Areas[P[K].Area].Reach[P[K].Reach].Start,
        FAas.Areas[P[K].Area].Reach[P[K].Reach].Stop]);
      Inc(AreaCount);
    end;
  end;

begin
  Points := [From];
  Gap := 0;
  AreaCount := 0;
  Result := FAas <> nil;
  if not Result then
  begin
    Points := Concat(Points, [Goal]);
    Gap := PointsDistance(From, Goal);
    Exit;
  end;
  FromArea := FAas.OriginAreaNum(From);
  ToArea := FAas.OriginAreaNum(Goal);
  if (FromArea <> 0) and (ToArea <> 0) and FAas.FindPath(FromArea, ToArea, AllFlags, Path, True) then
  begin
    AddPath(Path);
    Points := Concat(Points, [Goal]);
    Exit;
  end;
  { the areas reachable from FromArea, and those that reach ToArea }
  N := Length(FAas.Areas);
  SetLength(Fwd, N);
  SetLength(Back, N);
  if Length(FAasIncoming) <> N then
  begin
    SetLength(FAasIncoming, N);
    for A := 1 to N - 1 do
      for R := 0 to High(FAas.Areas[A].Reach) do
      begin
        B := FAas.Areas[A].Reach[R].ToArea;
        if (B > 0) and (B < N) then
          FAasIncoming[B] := Concat(FAasIncoming[B], [A]);
      end;
  end;
  SetLength(Queue, N);
  if FromArea > 0 then
  begin
    Fwd[FromArea] := True;
    Queue[0] := FromArea;
    Head := 0;
    J := 1;
    while Head < J do
    begin
      A := Queue[Head];
      Inc(Head);
      for R := 0 to High(FAas.Areas[A].Reach) do
      begin
        B := FAas.Areas[A].Reach[R].ToArea;
        if (B > 0) and (B < N) and not Fwd[B] then
        begin
          Fwd[B] := True;
          Queue[J] := B;
          Inc(J);
        end;
      end;
    end;
  end;
  if ToArea > 0 then
  begin
    Back[ToArea] := True;
    Queue[0] := ToArea;
    Head := 0;
    J := 1;
    while Head < J do
    begin
      A := Queue[Head];
      Inc(Head);
      for B in FAasIncoming[A] do
        if not Back[B] then
        begin
          Back[B] := True;
          Queue[J] := B;
          Inc(J);
        end;
    end;
  end;
  { points of each part: where reachabilities enter its areas }
  { (sized for every reachability first: growing them one by one was
    quadratic) }
  I := 1;
  for A := 1 to N - 1 do
    Inc(I, Length(FAas.Areas[A].Reach));
  SetLength(FwdPts, I);
  SetLength(FwdArea, I);
  SetLength(BackPts, I);
  SetLength(BackArea, I);
  FwdPts[0] := From;
  FwdArea[0] := FromArea;
  BackPts[0] := Goal;
  BackArea[0] := ToArea;
  I := 1;
  J := 1;
  for A := 1 to N - 1 do
    for R := 0 to High(FAas.Areas[A].Reach) do
    begin
      B := FAas.Areas[A].Reach[R].ToArea;
      if (B <= 0) or (B >= N) then
        Continue;
      if Fwd[B] and Fwd[A] then
      begin
        FwdPts[I] := FAas.Areas[A].Reach[R].Stop;
        FwdArea[I] := B;
        Inc(I);
      end;
      if Back[B] and Back[A] then
      begin
        BackPts[J] := FAas.Areas[A].Reach[R].Stop;
        BackArea[J] := B;
        Inc(J);
      end;
    end;
  SetLength(FwdPts, I);
  SetLength(FwdArea, I);
  SetLength(BackPts, J);
  SetLength(BackArea, J);
  { the reachable point nearest the goal, then the point that reaches the
    goal nearest to it (two passes: a search over all pairs took a minute
    on big maps) }
  Best := MaxSingle;
  BestA := 0;
  for I := 0 to High(FwdPts) do
  begin
    D := PointsDistanceSqr(FwdPts[I], Goal);
    if D < Best then
    begin
      Best := D;
      BestA := I;
    end;
  end;
  Best := MaxSingle;
  BestB := 0;
  for J := 0 to High(BackPts) do
  begin
    D := PointsDistanceSqr(FwdPts[BestA], BackPts[J]);
    if D < Best then
    begin
      Best := D;
      BestB := J;
    end;
  end;
  Gap := Sqrt(Best);
  if (FromArea > 0) and (BestA > 0) and FAas.FindPath(FromArea, FwdArea[BestA], AllFlags, Path, True) then
    AddPath(Path);
  if BestA > 0 then
    Points := Concat(Points, [FwdPts[BestA]]);
  if BestB > 0 then
  begin
    Points := Concat(Points, [BackPts[BestB]]);
    if (ToArea > 0) and FAas.FindPath(BackArea[BestB], ToArea, AllFlags, Path, True) then
      AddPath(Path);
  end;
  Points := Concat(Points, [Goal]);
end;

function TD3Game.TargetsOf(const E: TD3MapEntity): TD3MapEntityArray;
var
  I: Integer;
  T: TD3MapEntity;
begin
  Result := nil;
  for I := 0 to E.Pairs.Count - 1 do
    if Copy(LowerCase(E.Pairs.Names[I]), 1, 6) = 'target' then
    begin
      T := FindEntity(E.Pairs.ValueFromIndex[I]);
      if T <> nil then
        Result := Concat(Result, [T]);
    end;
end;

procedure TD3Game.GivePDA(const AName: String; const Quiet: Boolean);
var
  N: String;
  D: TD3PdaDecl;
begin
  N := LowerCase(Trim(AName));
  if N = '' then
    N := 'personal';
  if FPdas.IndexOf(N) >= 0 then
    Exit;
  FPdas.Add(N);
  D := PdaDecl(N);
  if D = nil then
  begin
    WritelnWarning('Doom3World', 'PDA decl "%s" not found', [N]);
    Exit;
  end;
  WritelnLog('Doom3World', 'PDA acquired: %s (%s, %d emails)', [N, D.FullName, D.Emails.Count]);
  if not Quiet then
    Message('PDA: ' + D.FullName);
end;

procedure TD3Game.GiveEmail(const AName: String);
var
  N: String;
  D: TD3EmailDecl;
begin
  N := LowerCase(Trim(AName));
  if (N = '') or (FEmails.IndexOf(N) >= 0) then
    Exit;
  FEmails.Add(N);
  D := EmailDecl(N);
  if D = nil then
  begin
    WritelnWarning('Doom3World', 'Email decl "%s" not found', [N]);
    Exit;
  end;
  WritelnLog('Doom3World', 'Email received: %s ("%s")', [N, D.Subject]);
  Message('New email: ' + D.Subject);
end;

procedure TD3Game.GiveVideo(const AName: String);
var
  N: String;
  D: TD3VideoDecl;
begin
  N := LowerCase(Trim(AName));
  if (N = '') or (FVideos.IndexOf(N) >= 0) then
    Exit;
  FVideos.Add(N);
  D := VideoDecl(N);
  if D <> nil then
    WritelnLog('Doom3World', 'Video acquired: %s (%s)', [N, D.VideoName])
  else
    WritelnWarning('Doom3World', 'Video decl "%s" not found', [N]);
end;

function TD3Game.ObjectiveCount: Integer;
begin
  Result := Length(FObjectives);
end;

function TD3Game.Objective(const I: Integer): TD3Objective;
begin
  Result := FObjectives[I];
end;

procedure TD3Game.GiveObjective(const Title, Text, Screenshot: String);
var
  I: Integer;
begin
  { idPlayer::GiveObjective: once per title }
  for I := 0 to High(FObjectives) do
    if SameText(FObjectives[I].Title, Title) then
      Exit;
  SetLength(FObjectives, Length(FObjectives) + 1);
  FObjectives[High(FObjectives)].Title := Title;
  FObjectives[High(FObjectives)].Text := Text;
  FObjectives[High(FObjectives)].Screenshot := Screenshot;
  FObjectives[High(FObjectives)].Complete := False;
  FObjectiveNotice := 'New Objective';
  FObjectiveNoticeTitle := Title;
  FObjectiveNoticeText := Text;
  FObjectiveNoticeTime := FTime;
  FObjectiveNoticePos := PlayerFeet;
  WritelnLog('Doom3World', 'New objective: %s (%s)', [Title, Text]);
end;

procedure TD3Game.AddObjectiveRemoval(const E: TD3MapEntity);
var
  I: Integer;
begin
  for I := 0 to High(FObjectiveRemovals) do
    if FObjectiveRemovals[I].Entity = E then
      Exit;
  I := Length(FObjectiveRemovals);
  SetLength(FObjectiveRemovals, I + 1);
  FObjectiveRemovals[I].Entity := E;
  FObjectiveRemovals[I].Time := FTime + 2;
  FObjectiveRemovals[I].PosSet := False;
end;

procedure TD3Game.CompleteObjective(const Title, Text: String);
var
  I: Integer;
begin
  for I := 0 to High(FObjectives) do
    if SameText(FObjectives[I].Title, Title) then
      FObjectives[I].Complete := True;
  FObjectiveNotice := 'Objective Complete';
  FObjectiveNoticeTitle := Title;
  FObjectiveNoticeText := Text;
  FObjectiveNoticeTime := FTime;
  FObjectiveNoticePos := PlayerFeet;
  WritelnLog('Doom3World', 'Objective complete: %s', [Title]);
end;

procedure TD3Game.ShowTip(const Title, Tip: String);
begin
  FTipTitle := Title;
  FTipText := Tip;
  FTipTime := FTime;
  FTipPos := PlayerFeet;
  WritelnLog('Doom3World', 'Tip: %s: %s', [Title, Tip]);
end;

procedure TD3Game.HideTip;
begin
  if FTipText = '' then
    Exit;
  FTipTitle := '';
  FTipText := '';
  WritelnLog('Doom3World', 'Tip hidden');
end;

function TD3Game.RadioChatter: Boolean;
begin
  Result := FRadioUntil > FTime;
end;

function TD3Game.ViewFov: Single;
var
  F, FromFov: Single;
begin
  if (FFovTime <= 0) or (FTime >= FFovStart + FFovTime) then
    Exit(FFovTo);
  F := (FTime - FFovStart) / FFovTime;
  FromFov := FFovFrom;
  if FromFov <= 0 then
    FromFov := 90;
  if FFovTo <= 0 then
    Result := FromFov + (90 - FromFov) * F
  else
    Result := FromFov + (FFovTo - FromFov) * F;
end;

function TD3Game.EntityFadeCount: Integer;
begin
  Result := FEntityFades.Count;
end;

function TD3Game.GiveItemDef(const DefName: String): Boolean;
var
  Def: TStringList;
  I: Integer;
  K, ItemName: String;
begin
  Result := False;
  Def := Decls.EntityDef(DefName);
  if Def = nil then
  begin
    WritelnWarning('Doom3World', 'target_give: no entityDef "%s"', [DefName]);
    Exit;
  end;
  ItemName := LangString(Def.Values['inv_name']);
  if ItemName = '' then
    ItemName := DefName;
  if Def.Values['spawnclass'] = 'idItemPowerup' then
    Result := GivePowerUp(StrToIntDef(Def.Values['type'], 0), StrToFloatDef(Def.Values['time'], 30, DefaultFormatSettings))
  else
  if (Def.Values['inv_carry'] <> '') or (Def.Values['spawnclass'] = 'idPDAItem') then
  begin
    FCarried.Add(ItemName);
    if Def.Values['spawnclass'] = 'idPDAItem' then
      GivePDA(Def.Values['pda_name']);
    Result := True;
  end else
    for I := 0 to Def.Count - 1 do
    begin
      K := LowerCase(Def.Names[I]);
      if (Copy(K, 1, 4) = 'inv_') and (K <> 'inv_carry') then
        if Give(Copy(K, 5, MaxInt), Def.ValueFromIndex[I]) then
          Result := True;
    end;
  if Result then
  begin
    WritelnLog('Doom3World', 'Given %s (%s)', [DefName, ItemName]);
    Message(ItemName);
  end;
end;

function TD3Game.ActivatePlayerInfo(const E: TD3MapEntity; const Cls: String): Boolean;
var
  SC, Key, Value, Def: String;
  Targets: TD3MapEntityArray;
  T: TD3MapEntity;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  Mon: TD3Monster;
  L, I, N, P: Integer;
  V: Single;
  C: TVector3;
  Fade: TD3EntityFade;
  Color: TVector4;
  Act: TD3Actor;
  F: TD3ScriptFunction;

  function IsClass(const AClass, ASpawnClass: String): Boolean;
  begin
    Result := (Cls = AClass) or SameText(SC, ASpawnClass);
  end;

begin
  Result := True;
  SC := E.Value('spawnclass');
  if IsClass('target_tip', 'idTarget_Tip') then
    ShowTip(LangString(E.Value('text_title')), LangString(E.Value('text_tip')))
  else
  if IsClass('target_primaryobjective', 'idTarget_SetPrimaryObjective') then
  begin
    FMissionObjective := LangString(E.Value('text'));
    WritelnLog('Doom3World', 'Mission objective: %s', [FMissionObjective]);
  end else
  if IsClass('item_objective', 'idObjective') then
  begin
    GiveObjective(LangString(E.Value('objectivetitle')), LangString(E.Value('objectivetext')),
      E.Value('screenshot'));
    AddObjectiveRemoval(E);
  end else
  if IsClass('item_objectivecomplete', 'idObjectiveComplete') then
  begin
    CompleteObjective(LangString(E.Value('objectivetitle')), LangString(E.Value('objectivetext')));
    AddObjectiveRemoval(E);
  end else
  if IsClass('func_radiochatter', 'idFuncRadioChatter') then
  begin
    { idFuncRadioChatter: the sound at the player, the HUD's radio for
      "time" seconds (Doom 3: the sound's length), then its targets }
    Value := E.Value('snd_radiochatter');
    if Value <> '' then
      PlaySoundAt(Value, FPlayerEye);
    FRadioUntil := FTime + E.FloatValue('time', 5);
    FRadioEntity := E;
    WritelnLog('Doom3World', 'Radio chatter %s (%s) for %s s', [E.Name, Value, FormatFloat('0.#', E.FloatValue('time', 5))]);
  end else
  if IsClass('target_setshaderparm', 'idTarget_SetShaderParm') then
  begin
    { idTarget_SetShaderParm: _color and shaderParmN on its targets;
      "toggle" flips 0 / 1 values for the next activation }
    Targets := TargetsOf(E);
    for T in Targets do
    begin
      B := FMap.FindBrush(T.Name);
      L := FMap.FindLight(T.Name);
      if E.HasKey('_color') then
      begin
        C := ParseVector3(E.Value('_color'), Vector3(1, 1, 1));
        if (B <> nil) and (B.Parms <> nil) then
        begin
          B.Parms.Parms[0] := C.X;
          B.Parms.Parms[1] := C.Y;
          B.Parms.Parms[2] := C.Z;
        end;
        if L >= 0 then
          for I := 0 to 2 do
            FMap.SetLightParm(L, I, C.Data[I]);
      end;
      for N := 0 to 11 do
      begin
        Key := 'shaderParm' + IntToStr(N);
        if not E.HasKey(Key) then
          Continue;
        V := E.FloatValue(Key, 0);
        if (B <> nil) and (B.Parms <> nil) then
          B.Parms.Parms[N] := V;
        if L >= 0 then
          FMap.SetLightParm(L, N, V);
        WritelnLog('Doom3World', '%s: %s shaderParm%d = %s', [E.Name, T.Name, N, FormatFloat('0.##', V)]);
        if E.BoolValue('toggle') and ((V = 0) or (V = 1)) then
          E.SetValue(Key, IntToStr(1 - Round(V)));
      end;
    end;
  end else
  if IsClass('target_setshadertime', 'idTarget_SetShaderTime') then
  begin
    for T in TargetsOf(E) do
    begin
      B := FMap.FindBrush(T.Name);
      if (B <> nil) and (B.Parms <> nil) then
        B.Parms.Parms[4] := -FTime;
      L := FMap.FindLight(T.Name);
      if L >= 0 then
        FMap.SetLightParm(L, 4, -FTime);
    end;
  end else
  if IsClass('target_fadeentity', 'idTarget_FadeEntity') then
  begin
    { idTarget_FadeEntity: its targets' color and alpha (a fog light's
      distance) fade to its own _color and shaderParm3 over fadetime, from
      the first one's }
    C := ParseVector3(E.Value('_color'), Vector3(1, 1, 1));
    Fade.From := EntityColor(E);
    for T in TargetsOf(E) do
      if HasEntityColor(T) then
      begin
        Fade.From := EntityColor(T);
        Break;
      end;
    for T in TargetsOf(E) do
    begin
      if not HasEntityColor(T) then
        Continue;
      Fade.EntityName := T.Name;
      Fade.To_ := Vector4(C.X, C.Y, C.Z, E.FloatValue('shaderParm3', 1));
      Fade.Start := FTime;
      Fade.Duration := E.FloatValue('fadetime', 0);
      AddEntityFade(Fade);
      WritelnLog('Doom3World', '%s: %s fades to %s in %s s', [E.Name, T.Name, C.ToString,
        FormatFloat('0.#', Fade.Duration)]);
    end;
  end else
  if IsClass('target_give', 'idTarget_Give') then
  begin
    { idTarget_Give: every "item*" key names an entityDef to give }
    for I := 0 to E.Pairs.Count - 1 do
      if Copy(LowerCase(E.Pairs.Names[I]), 1, 4) = 'item' then
        GiveItemDef(E.Pairs.ValueFromIndex[I]);
  end else
  if IsClass('target_remove', 'idTarget_Remove') then
  begin
    for T in TargetsOf(E) do
    begin
      RemoveEntity(T);
      WritelnLog('Doom3World', '%s removes %s', [E.Name, T.Name]);
    end;
  end else
  if IsClass('target_show', 'idTarget_Show') then
  begin
    for T in TargetsOf(E) do
    begin
      B := FMap.FindBrush(T.Name);
      if B <> nil then
        B.SetHidden(False);
      ME := FMap.FindModelEntity(T.Name);
      if ME <> nil then
      begin
        ME.Hidden := False;
        ME.Holder.Exists := True;
      end;
      WritelnLog('Doom3World', '%s shows %s', [E.Name, T.Name]);
    end;
  end else
  if IsClass('target_setkeyval', 'idTarget_SetKeyVal') then
  begin
    { idTarget_SetKeyVal: "keyval*" keys hold "key;value" for the targets
      (gui_ keys reach their GUIs) }
    for I := 0 to E.Pairs.Count - 1 do
      if Copy(LowerCase(E.Pairs.Names[I]), 1, 6) = 'keyval' then
      begin
        Value := E.Pairs.ValueFromIndex[I];
        P := Pos(';', Value);
        if P <= 0 then
          Continue;
        Key := Copy(Value, 1, P - 1);
        Value := Copy(Value, P + 1, MaxInt);
        for T in TargetsOf(E) do
        begin
          if Copy(LowerCase(Key), 1, 4) = 'gui_' then
            FMap.SetGuiParm(T, Key, Value)
          else
            T.SetValue(Key, Value);
          WritelnLog('Doom3World', '%s: %s %s = "%s"', [E.Name, T.Name, Key, Value]);
        end;
      end;
  end else
  if IsClass('target_setfov', 'idTarget_SetFov') then
  begin
    FFovFrom := ViewFov;
    FFovTo := E.FloatValue('fov', 0);
    FFovTime := E.FloatValue('time', 0);
    FFovStart := FTime;
    WritelnLog('Doom3World', '%s: fov %s in %s s', [E.Name, FormatFloat('0.#', FFovTo), FormatFloat('0.#', FFovTime)]);
  end else
  if IsClass('target_damage', 'idTarget_Damage') then
  begin
    Def := E.Value('def_damage', 'damage_generic');
    for T in TargetsOf(E) do
      for Mon in FMonsters do
        if SameText(Mon.Model.Entity.Name, T.Name) then
        begin
          WritelnLog('Doom3World', '%s hurts %s (%s)', [E.Name, T.Name, Def]);
          DamageMonster(Mon, DamageInfo(Def).Damage, Def, Vector3(0, -1, 0));
        end;
  end else
  if IsClass('target_endlevel', 'idTarget_EndLevel') then
  begin
    FEndLevelMap := E.Value('nextMap');
    if E.BoolValue('endOfGame') then
      Message('The end')
    else
      Message('Level complete: ' + FEndLevelMap);
    WritelnLog('Doom3World', 'End of level: next map "%s"', [FEndLevelMap]);
    if Assigned(FOnEndLevel) then
      FOnEndLevel(FEndLevelMap);
  end else
  if IsClass('target_checkpoint', 'idTarget_Checkpoint') then
  begin
    { Doom 3 BFG: "savegame autosave" (with g_checkpoints, on by default) }
    WritelnLog('Doom3World', 'Checkpoint %s', [E.Name]);
    if Assigned(FOnCheckpoint) then
      FOnCheckpoint(E.Name);
  end else
  if IsClass('target_giveemail', 'idTarget_GiveEmail') then
  begin
    if FPdas.Count > 0 then
      GiveEmail(E.Value('email'))
    else
      ShowTip(LangString(E.Value('text_infoTitle')), LangString(E.Value('text_PDANeeded')));
  end else
  if IsClass('target_lightfadein', 'idTarget_LightFadeIn') or IsClass('target_lightfadeout', 'idTarget_LightFadeOut') then
  begin
    for T in TargetsOf(E) do
    begin
      L := FMap.FindLight(T.Name);
      if (L >= 0) and (FMap.Light(L).Fog >= 0) then
        FadeFog(T, IsClass('target_lightfadein', 'idTarget_LightFadeIn'), E.FloatValue('fadetime', 0))
      else
      if L >= 0 then
      begin
        if IsClass('target_lightfadein', 'idTarget_LightFadeIn') then
        begin
          if not FMap.Light(L).StartOn then
          begin
            FMap.SetLightFade(L, 0);
            FMap.SetLightOn(L, True);
          end;
          FadeLight(L, 1, E.FloatValue('fadetime', 0));
        end else
          FadeLight(L, 0, E.FloatValue('fadetime', 0));
      end;
    end;
  end else
  if IsClass('target_enablelevelweapons', 'idTarget_EnableLevelWeapons') or
     IsClass('target_enableweapons', 'idTarget_EnableLevelWeapons') then
  begin
    { idTarget_EnableLevelWeapons: "disable" 1 hides the weapons, else they
      come back and "weapon" is selected 0.5 s later }
    FWeaponsDisabled := E.BoolValue('disable');
    if not FWeaponsDisabled and (E.Value('weapon') <> '') then
    begin
      FSelectWeaponName := E.Value('weapon');
      FSelectWeaponAt := FTime + 0.5;
    end;
    WritelnLog('Doom3World', 'Weapons %s (%s)', [Iff(FWeaponsDisabled, 'disabled', 'enabled'), E.Name]);
  end else
  if IsClass('target_removeweapons', 'idTarget_RemoveWeapons') then
  begin
    { idTarget_RemoveWeapons: every "weapon*" key, then the fists }
    for I := 0 to E.Pairs.Count - 1 do
      if Copy(LowerCase(E.Pairs.Names[I]), 1, 6) = 'weapon' then
        RemoveWeapon(E.Pairs.ValueFromIndex[I]);
    if WeaponSlot('weapon_fists') >= 0 then
      SelectWeapon(WeaponSlot('weapon_fists'));
  end else
  if IsClass('target_setinfluence', 'idTarget_SetInfluence') then
    ActivateInfluence(E)
  else
  if SameText(SC, 'idTarget_CallObjectFunction') then
  begin
    { idTarget_CallObjectFunction (target_ai_followalternatepath1...): its
      "call" method of each target's script object, in a thread of its own }
    for T in TargetsOf(E) do
      for Act in FActors do
        if SameText(Act.Model.Entity.Name, T.Name) and (Act.Obj <> nil) then
        begin
          F := Act.Obj.Typ.FindMethodToRun(E.Value('call'));
          if F <> nil then
          begin
            FScript.StartThread(F, Act.Handle);
            WritelnLog('Doom3World', '%s calls %s.%s', [E.Name, T.Name, E.Value('call')]);
          end else
            WritelnWarning('Doom3World', '%s: %s has no method %s', [E.Name, T.Name, E.Value('call')]);
        end;
  end else
  if IsClass('target_sessioncommand', 'idTarget_SessionCommand') or
     IsClass('target_levelsp', 'idTarget_LevelTrigger') then
    Unsupported('activating ' + Cls)
  else
    Result := False;
end;

function TD3Game.HasEntityColor(const E: TD3MapEntity): Boolean;
var
  B: TD3BrushEntity;
begin
  B := FMap.FindBrush(E.Name);
  Result := ((B <> nil) and (B.Parms <> nil)) or (FMap.FindLight(E.Name) >= 0);
end;

function TD3Game.EntityColor(const E: TD3MapEntity): TVector4;
var
  B: TD3BrushEntity;
  L: Integer;
begin
  { idEntity::GetColor, idLight::GetColor: the shader parms 0..3; a light
    that is off is black }
  B := FMap.FindBrush(E.Name);
  L := FMap.FindLight(E.Name);
  if (B <> nil) and (B.Parms <> nil) then
    Result := Vector4(B.Parms.Parms[0], B.Parms.Parms[1], B.Parms.Parms[2], B.Parms.Parms[3])
  else
  if L >= 0 then
  begin
    Result := Vector4(FMap.Light(L).Parms.Parms[0], FMap.Light(L).Parms.Parms[1],
      FMap.Light(L).Parms.Parms[2], FMap.Light(L).Parms.Parms[3]);
    if not FMap.Light(L).StartOn then
      Result := Vector4(0, 0, 0, Result.W);
  end else
    Result := Vector4(1, 1, 1, 1);
end;

procedure TD3Game.AddEntityFade(const Fade: TD3EntityFade);
var
  I: Integer;
begin
  for I := FEntityFades.Count - 1 downto 0 do
    if SameText(FEntityFades[I].EntityName, Fade.EntityName) then
      FEntityFades.Delete(I);
  FEntityFades.Add(Fade);
end;

procedure TD3Game.FadeFog(const E: TD3MapEntity; const FadeIn: Boolean; const Seconds: Single);
var
  Fade: TD3EntityFade;
  C: TVector3;
  L: Integer;
begin
  { idLight::FadeIn and FadeOut on a fog light: to its _color or to black,
    both with alpha 1, the default distance (500) }
  L := FMap.FindLight(E.Name);
  Fade.EntityName := E.Name;
  Fade.From := EntityColor(E);
  if FadeIn then
  begin
    C := E.VectorValue('_color', Vector3(1, 1, 1));
    Fade.To_ := Vector4(C.X, C.Y, C.Z, 1);
    if not FMap.Light(L).StartOn then
    begin
      FMap.SetLightParm(L, 0, 0);
      FMap.SetLightParm(L, 1, 0);
      FMap.SetLightParm(L, 2, 0);
      FMap.SetLightOn(L, True);
    end;
  end else
    Fade.To_ := Vector4(0, 0, 0, 1);
  Fade.Start := FTime;
  Fade.Duration := Seconds;
  AddEntityFade(Fade);
end;

procedure TD3Game.FadeEntityColor(const AName: String; const Color: TVector3; const Seconds: Single);
var
  Fade: TD3EntityFade;
  E: TD3MapEntity;
begin
  E := FindEntity(AName);
  if (E = nil) or not HasEntityColor(E) then
    Exit;
  Fade.EntityName := AName;
  Fade.From := EntityColor(E);
  Fade.To_ := Vector4(Color.X, Color.Y, Color.Z, Fade.From.W);
  Fade.Start := FTime;
  Fade.Duration := Seconds;
  AddEntityFade(Fade);
end;

function TD3Speaker.FadeFactor(const Time: Single): Single;
begin
  if FadeTime <= 0 then
    Result := FadeTo
  else
    Result := FadeFrom + (FadeTo - FadeFrom) * EnsureRange((Time - FadeStart) / FadeTime, 0, 1);
end;

procedure TD3Game.FadeScriptSound(const E: TD3MapEntity; const Handle, Channel: Integer;
  const Decibels, Seconds: Single);
var
  S: TD3Speaker;
  Target: Single;
  Key: String;
  F: TD3SoundFade;
  Playing: TCastlePlayingSoundSource;
begin
  { fadeSound( channel, to (dB), over (s) ): idEntity::Event_FadeSound;
    channel 0 (SND_CHANNEL_ANY) fades all the entity's sounds }
  Target := Min(1, Power(10, Decibels / 20));
  S := SpeakerOf(E.Name);
  if S <> nil then
  begin
    if not S.Faded then
      S.FadeTo := 1;
    S.FadeFrom := S.FadeFactor(FTime);
    S.Faded := True;
    S.FadeTo := Target;
    S.FadeStart := FTime;
    S.FadeTime := Seconds;
    if S.Source <> nil then
      S.Source.Volume := S.Source.Volume * S.FadeFactor(FTime);
  end;
  for Key in FScriptSounds.Keys do
    if (Copy(Key, 1, Length(IntToStr(Handle)) + 1) = IntToStr(Handle) + ':') and
       ((Channel = 0) or (Key = IntToStr(Handle) + ':' + IntToStr(Channel))) and
       FScriptSounds.TryGetValue(Key, Playing) then
    begin
      F.Key := Key;
      F.From := Playing.Volume;
      F.ToVolume := Target;
      F.Start := FTime;
      F.Time := Seconds;
      FSoundFades := Concat(FSoundFades, [F]);
    end;
end;

procedure TD3Game.UpdateSoundFades;
var
  I: Integer;
  Playing: TCastlePlayingSoundSource;
  T: Single;
begin
  for I := High(FSoundFades) downto 0 do
  begin
    if FSoundFades[I].Time <= 0 then
      T := 1
    else
      T := EnsureRange((FTime - FSoundFades[I].Start) / FSoundFades[I].Time, 0, 1);
    if FScriptSounds.TryGetValue(FSoundFades[I].Key, Playing) then
      Playing.Volume := FSoundFades[I].From + (FSoundFades[I].ToVolume - FSoundFades[I].From) * T
    else
      T := 1;
    if T >= 1 then
      Delete(FSoundFades, I, 1);
  end;
end;

function TD3Game.SpeakerOf(const AName: String): TD3Speaker;
var
  S: TD3Speaker;
begin
  for S in FSpeakers do
    if SameText(S.Entity.Name, AName) then
      Exit(S);
  Result := nil;
end;

procedure TD3Game.SetSpeakerDemonic(const AName: String; const Demonic: Boolean);
var
  S: TD3Speaker;
begin
  { idTarget_SetInfluence: "overlayDemonic" plays snd_demonic over the
    speaker's sound, else it replaces it until restored }
  S := SpeakerOf(AName);
  if S = nil then
    Exit;
  if Demonic then
  begin
    if not S.Entity.BoolValue('overlaydemonic') then
    begin
      S.DemonicOff := True;
      S.Transform.Exists := False;
    end;
    PlaySoundAt(S.Entity.Value('snd_demonic'), S.Home);
  end else
  begin
    S.DemonicOff := False;
    S.Transform.Exists := True;
  end;
end;

procedure TD3Game.SetGuisDemonic(const AName: String; const Demonic: Boolean);
var
  T: TD3MapEntity;
  J: Integer;
  Suffix, Normal, Demon: String;
begin
  { gui / gui_demonic, gui2 / gui_demonic2, gui3 / gui_demonic3 }
  T := FindEntity(AName);
  if T = nil then
    Exit;
  for J := 1 to 3 do
  begin
    if J = 1 then
      Suffix := ''
    else
      Suffix := IntToStr(J);
    Normal := T.Value('gui' + Suffix);
    Demon := T.Value('gui_demonic' + Suffix);
    if (Normal = '') or (Demon = '') then
      Continue;
    if Demonic then
      FMap.ReplaceGui(T.Name, Normal, Demon, T.Pairs)
    else
      FMap.ReplaceGui(T.Name, Demon, Normal, T.Pairs);
  end;
end;

procedure TD3Game.ActivateInfluence(const E: TD3MapEntity);
var
  Inf, I: TD3Influence;
  Targets: TD3MapEntityArray;
  T: TD3MapEntity;
  Lights, Sounds, Guis: Boolean;
  Radius: Single;
  B: TD3BrushEntity;
begin
  Inf := nil;
  for I in FInfluences do
    if I.Entity = E then
      Inf := I;
  if Inf = nil then
  begin
    { idTarget_SetInfluence::Event_GatherEntities: its targets, or the
      entities within "radius"; lights and static entities with
      "color_demonic" }
    Inf := TD3Influence.Create;
    Inf.Entity := E;
    Inf.Delay := E.FloatValue('delay', 0);
    Inf.ActivateAt := -1;
    Inf.ClearFlashAt := -1;
    Inf.RestoreAt := -1;
    Inf.FovEndAt := -1;
    FInfluences.Add(Inf);
    Lights := E.BoolValue('effect_lights') or E.BoolValue('effect_all');
    Sounds := E.BoolValue('effect_sounds') or E.BoolValue('effect_all');
    Guis := E.BoolValue('effect_guis') or E.BoolValue('effect_all');
    if E.BoolValue('targetsonly') then
      Targets := TargetsOf(E)
    else
    begin
      Targets := nil;
      Radius := E.FloatValue('radius', 0);
      for T in FMap.MapFile.Entities do
        if (T <> E) and (PointsDistance(T.Origin, E.Origin) <= Radius) then
          Targets := Concat(Targets, [T]);
    end;
    for T in Targets do
    begin
      if Sounds and T.HasKey('snd_demonic') and (SpeakerOf(T.Name) <> nil) then
      begin
        Inf.Speakers := Concat(Inf.Speakers, [T.Name]);
        Continue;
      end;
      if Guis and T.HasKey('gui_demonic') and T.HasKey('gui') then
      begin
        Inf.Guis := Concat(Inf.Guis, [T.Name]);
        Continue;
      end;
      if not T.HasKey('color_demonic') then
        Continue;
      if FMap.FindLight(T.Name) >= 0 then
      begin
        if Lights then
          Inf.Lights := Concat(Inf.Lights, [T.Name]);
      end else
      begin
        B := FMap.FindBrush(T.Name);
        if (B <> nil) and (B.Parms <> nil) then
          Inf.Statics := Concat(Inf.Statics, [T.Name]);
      end;
    end;
  end;
  if E.BoolValue('triggeractivate') then
  begin
    if Inf.RestoreOnTrigger then
    begin
      Inf.RestoreOnTrigger := False;
      RestoreInfluence(Inf);
      Exit;
    end;
    Inf.RestoreOnTrigger := True;
  end;
  if Inf.Delay > 0 then
  begin
    Inf.ActivateAt := FTime + Inf.Delay;
    Inf.Delay := 0;
    Exit;
  end;
  ApplyInfluence(Inf);
end;

procedure TD3Game.ApplyInfluence(const Inf: TD3Influence);
var
  E, T: TD3MapEntity;
  N: String;
  FadeTime, FlashIn: Single;
  Fov, L, LightIndex: Integer;
begin
  E := Inf.Entity;
  Inf.ActivateAt := -1;
  if E.BoolValue('triggertargets') then
    ActivateTargetsNow(E);
  { a white flash in and out (Event_Flash) }
  FlashIn := E.FloatValue('flashin', 0);
  if FlashIn > 0 then
  begin
    StartFade(Vector4(1, 1, 1, 1), FlashIn);
    Inf.ClearFlashAt := FTime + FlashIn;
    Inf.FlashSeconds := FlashIn;
    if E.Value('snd_flashin') <> '' then
      PlaySoundAt(E.Value('snd_flashin'), FPlayerEye);
  end;
  if E.Value('snd_influence') <> '' then
    PlaySoundAt(E.Value('snd_influence'), FPlayerEye);
  if E.Value('switchtoview') <> '' then
  begin
    T := FindEntity(E.Value('switchtoview'));
    if T <> nil then
      Activate(T);
  end;
  Fov := E.IntValue('fov', 0);
  if Fov <> 0 then
  begin
    FFovFrom := ViewFov;
    FFovTo := Fov;
    FFovTime := E.FloatValue('fovtime', 0);
    FFovStart := FTime;
    { Think: back to the default fov once there, unless "leaveFOV" }
    if not E.BoolValue('leavefov') then
      Inf.FovEndAt := FTime + FFovTime;
  end;
  FadeTime := E.FloatValue('fade_time', 0.25);
  for N in Inf.Statics do
  begin
    T := FindEntity(N);
    if T <> nil then
      FadeEntityColor(N, ParseVector3(T.Value('color_demonic'), Vector3(1, 1, 1)), FadeTime);
  end;
  if Inf.LightColors = nil then
  begin
    SetLength(Inf.LightColors, Length(Inf.Lights));
    for L := 0 to High(Inf.Lights) do
    begin
      LightIndex := FMap.FindLight(Inf.Lights[L]);
      Inf.LightColors[L] := Vector3(FMap.Light(LightIndex).Parms.Parms[0], FMap.Light(LightIndex).Parms.Parms[1],
        FMap.Light(LightIndex).Parms.Parms[2]);
    end;
  end;
  for N in Inf.Lights do
  begin
    T := FindEntity(N);
    if T <> nil then
      FadeEntityColor(N, ParseVector3(T.Value('color_demonic'), ParseVector3(T.Value('_color'), Vector3(1, 1, 1))),
        FadeTime);
    if (T <> nil) and (T.Value('mat_demonic') <> '') then
      FMap.SetLightShader(FMap.FindLight(N), T.Value('mat_demonic'));
  end;
  for N in Inf.Speakers do
    SetSpeakerDemonic(N, True);
  for N in Inf.Guis do
    SetGuisDemonic(N, True);
  FInfluenceLevel := E.IntValue('influencelevel', 0);
  if E.HasKey('snapangle') then
  begin
    FTeleportPending := True;
    FTeleportPos := PlayerFeet;
    FTeleportYaw := E.FloatValue('snapangle', 0);
  end;
  if E.BoolValue('effect_vision') then
  begin
    FInfluenceMaterial := E.Value('mtrvision');
    FInfluenceRadius := E.FloatValue('visionradius', 0);
    FInfluencePos := E.Origin;
    FInfluenceSkin := E.Value('skinvision');
  end;
  if E.Value('mtrworld') <> '' then
    Unsupported('target_setinfluence mtrWorld');
  if not Inf.RestoreOnTrigger then
    Inf.RestoreAt := FTime + E.FloatValue('time', 0);
  WritelnLog('Doom3World', 'Influence %s on: %d lights, %d entities, %d speakers, %d GUIs, level %d%s',
    [E.Name, Length(Inf.Lights), Length(Inf.Statics), Length(Inf.Speakers), Length(Inf.Guis), FInfluenceLevel,
     Iff(FInfluenceMaterial <> '', ', vision ' + FInfluenceMaterial, '')]);
end;

procedure TD3Game.RestoreInfluence(const Inf: TD3Influence);
var
  E, T: TD3MapEntity;
  N: String;
  FadeTime, FlashOut: Single;
  L: Integer;
begin
  E := Inf.Entity;
  Inf.RestoreAt := -1;
  FlashOut := E.FloatValue('flashout', 0);
  if FlashOut > 0 then
  begin
    StartFade(Vector4(1, 1, 1, 1), FlashOut);
    Inf.ClearFlashAt := FTime + FlashOut;
    Inf.FlashSeconds := FlashOut;
    if E.Value('snd_flashout') <> '' then
      PlaySoundAt(E.Value('snd_flashout'), FPlayerEye)
    else
    if E.Value('snd_flashin') <> '' then
      PlaySoundAt(E.Value('snd_flashin'), FPlayerEye);
  end;
  FadeTime := E.FloatValue('fade_time', 0.25);
  for N in Inf.Statics do
    FadeEntityColor(N, Vector3(1, 1, 1), FadeTime);
  { Doom 3 fades them to "_color"; the colors they had keep lights a script
    or a fade had changed }
  for L := 0 to High(Inf.Lights) do
  begin
    if L <= High(Inf.LightColors) then
      FadeEntityColor(Inf.Lights[L], Inf.LightColors[L], FadeTime);
    { back to its "texture" unless "leave_demonic_mat" }
    T := FindEntity(Inf.Lights[L]);
    if (T <> nil) and (T.Value('mat_demonic') <> '') and not T.BoolValue('leave_demonic_mat') then
      FMap.SetLightShader(FMap.FindLight(Inf.Lights[L]), T.Value('texture'));
  end;
  for N in Inf.Speakers do
    SetSpeakerDemonic(N, False);
  for N in Inf.Guis do
    SetGuisDemonic(N, False);
  FInfluenceLevel := 0;
  FInfluenceMaterial := '';
  FInfluenceSkin := '';
  FInfluenceRadius := 0;
  FFovTo := 0;
  FFovTime := 0;
  Inf.FovEndAt := -1;
  WritelnLog('Doom3World', 'Influence %s restored', [E.Name]);
end;

procedure TD3Game.UpdateInfluences;
var
  Inf: TD3Influence;
begin
  for Inf in FInfluences do
  begin
    if (Inf.ActivateAt >= 0) and (FTime >= Inf.ActivateAt) then
      ApplyInfluence(Inf);
    if (Inf.ClearFlashAt >= 0) and (FTime >= Inf.ClearFlashAt) then
    begin
      Inf.ClearFlashAt := -1;
      StartFade(Vector4(0, 0, 0, 0), Inf.FlashSeconds);
    end;
    if (Inf.FovEndAt >= 0) and (FTime >= Inf.FovEndAt) then
    begin
      Inf.FovEndAt := -1;
      FFovTo := 0;
      FFovTime := 0;
    end;
    if (Inf.RestoreAt >= 0) and (FTime >= Inf.RestoreAt) then
      RestoreInfluence(Inf);
  end;
end;

function TD3Game.InfluenceAlpha: Single;
var
  D: Single;
begin
  if FInfluenceMaterial = '' then
    Exit(0);
  Result := 1;
  { idPlayerView::InfluenceVision: stronger nearer the entity }
  if FInfluenceRadius > 0 then
  begin
    D := PointsDistance(CgeToD3(PlayerFeet), FInfluencePos);
    if D < FInfluenceRadius then
      Result := 1 - EnsureRange(D / FInfluenceRadius, 0, 1);
  end;
end;

procedure TD3Game.UpdatePlayerInfo;
var
  I: Integer;
  Fade: TD3EntityFade;
  F: Single;
  Color: TVector4;
  B: TD3BrushEntity;
  L: Integer;
  E: TD3MapEntity;
begin
  { idTarget_Tip: hidden once the player walks 96 units, 2 s on }
  if (FTipText <> '') and (FTime - FTipTime >= 2) and (PointsDistance(PlayerFeet, FTipPos) > 96) then
    HideTip;
  { idObjective::Event_HideObjective: 64 units after 2 s }
  if (FObjectiveNotice <> '') and (FTime - FObjectiveNoticeTime >= 2) and
     (PointsDistance(PlayerFeet, FObjectiveNoticePos) > 64) then
  begin
    FObjectiveNotice := '';
    WritelnLog('Doom3World', 'Objective notice hidden');
  end;
  for I := High(FObjectiveRemovals) downto 0 do
    if FTime >= FObjectiveRemovals[I].Time then
    begin
      if not FObjectiveRemovals[I].PosSet then
      begin
        FObjectiveRemovals[I].Pos := PlayerFeet;
        FObjectiveRemovals[I].PosSet := True;
      end else
      if PointsDistance(PlayerFeet, FObjectiveRemovals[I].Pos) > 64 then
      begin
        E := FObjectiveRemovals[I].Entity;
        Delete(FObjectiveRemovals, I, 1);
        if not EntityRemoved(E.Name) then
          RemoveEntity(E);
      end;
    end;
  { the radio chatter ends: the entity's targets }
  if (FRadioUntil > 0) and (FTime >= FRadioUntil) then
  begin
    FRadioUntil := 0;
    E := FRadioEntity;
    FRadioEntity := nil;
    if E <> nil then
    begin
      WritelnLog('Doom3World', 'Radio chatter %s ends', [E.Name]);
      ActivateTargetsNow(E);
    end;
  end;
  UpdateInfluences;
  { target_fadeentity fades }
  for I := FEntityFades.Count - 1 downto 0 do
  begin
    Fade := FEntityFades[I];
    if Fade.Duration <= 0 then
      F := 1
    else
      F := EnsureRange((FTime - Fade.Start) / Fade.Duration, 0, 1);
    Color := Fade.From + (Fade.To_ - Fade.From) * F;
    B := FMap.FindBrush(Fade.EntityName);
    if (B <> nil) and (B.Parms <> nil) then
    begin
      B.Parms.Parms[0] := Color.X;
      B.Parms.Parms[1] := Color.Y;
      B.Parms.Parms[2] := Color.Z;
      B.Parms.Parms[3] := Color.W;
    end;
    L := FMap.FindLight(Fade.EntityName);
    if L >= 0 then
    begin
      FMap.SetLightParm(L, 0, Color.X);
      FMap.SetLightParm(L, 1, Color.Y);
      FMap.SetLightParm(L, 2, Color.Z);
      FMap.SetLightParm(L, 3, Color.W);
    end;
    if F >= 1 then
      FEntityFades.Delete(I);
  end;
end;

function TD3Game.BarrelPosition(const W: TD3Weapon): TVector3;
var
  JointPos: TVector3;
begin
  if (W <> nil) and (W.View <> nil) and W.View.JointPosition('barrel', JointPos) then
    Result := W.View.Scene.LocalToWorld(JointPos)
  else
    Result := FPlayerEye + PlayerViewDir * 20;
end;

procedure TD3Game.DropHeldProjectile(const W: TD3Weapon);
var
  I: Integer;
begin
  if (W = nil) or (W.HeldProjectile = nil) then
    Exit;
  for I := FProjectiles.Count - 1 downto 0 do
    if FProjectiles[I] = W.HeldProjectile then
    begin
      if FProjectiles[I].Trail <> nil then
      begin
        FProjectiles[I].Trail.Stopped := True;
        FProjectiles[I].Trail.Persistent := False;
      end;
      FProjectiles.Delete(I);
    end;
  W.HeldProjectile := nil;
end;

procedure TD3Game.AddDecal(const MaterialName: String; const Position, Normal: TVector3;
  const Size: Single);
var
  WorldScenes, EntityScenes: array of TCastleScene;
  I: Integer;
  B: TD3BrushEntity;
begin
  if FMap = nil then
    Exit;
  { the menu's "Decals" option }
  if not Settings.Bool('g_decals', True) then
    Exit;
  if FDecals.Scene.Parent = nil then
    FMap.Add(FDecals.Scene);
  { idRenderWorld::ProjectDecalOntoWorld: the areas' surfaces and the
    static entities (brush entities, static models) around the hit }
  WorldScenes := nil;
  for I := 0 to FMap.AreaCount - 1 do
    if FMap.AreaScene(I) <> nil then
      WorldScenes := Concat(WorldScenes, [FMap.AreaScene(I)]);
  { merged static entities are world geometry too }
  for I := 0 to FMap.StaticGroupCount - 1 do
    if FMap.StaticGroupScene(I) <> nil then
      WorldScenes := Concat(WorldScenes, [FMap.StaticGroupScene(I)]);
  EntityScenes := nil;
  for B in FMap.Brushes do
    if (B.Scene <> nil) and B.Scene.Exists then
      EntityScenes := Concat(EntityScenes, [TCastleScene(B.Scene)]);
  if FDecals.Project(MaterialName, Position, Normal, Size, FTime, WorldScenes, EntityScenes) then
    WritelnLog('Doom3World', 'Decal %s at %s (size %s, %d decals, %d triangles, %d entity scenes)',
      [MaterialName, Position.ToString, FormatFloat('0.#', Size), FDecals.Decals.Count,
       FDecals.TriangleCount, FDecals.TargetCount])
  else
    WritelnLog('Doom3World', 'Decal %s at %s (size %s): no surface in the projection box',
      [MaterialName, Position.ToString, FormatFloat('0.#', Size)]);
end;

function TD3Game.EmitWound(const E: TD3MapEntity; const Def: TStringList; const Position, Direction: TVector3): String;
var
  Key, Who, SurfType: String;  Splats: TStringList;
  I, Tris: Integer;
  ME: TD3ModelEntity;
  Dir, Normal: TVector3;
  HitDist: Single;

begin
  { idAnimatedEntity::AddDamageEffect: the surface type of the triangle
    hit, else the entity's default (idActor::GetDefaultSurfaceType: flesh;
    every hit entity here is an actor or the player) }
  SurfType := '';
  if E <> nil then
    SurfType := WoundSurfaceType(E, Position, Direction);
  if SurfType = '' then
    SurfType := 'flesh';
  Result := SurfType;
  { AddLocalDamageEffect: the hit entity's smoke_wound_<type> }
  Key := '';
  Who := 'player';
  if E <> nil then
  begin
    Key := E.Value('smoke_wound_' + SurfType);
    Who := E.Name;
  end;
  if (Key = '') and (Def <> nil) then
    Key := Def.Values['smoke_wound_' + SurfType];
  if Key <> '' then
    EmitSmoke(Key, Who + ' smoke_wound_' + SurfType, Position, AxisFromDirection(CgeToD3(Direction)));
  { idActor::AddDamageEffect: the wound decal on the model
    (idRenderModelOverlay: mtr_wound_<type> projected along the shot, it
    moves with the mesh) }
  if (E <> nil) and (E.Value('mtr_wound_' + SurfType) <> '') and not Direction.IsZero then
  begin
    ME := FMap.FindModelEntity(E.Name);
    if (ME <> nil) and (ME.Instance <> nil) and (ME.Instance.Scene <> nil) then
    begin
      Tris := ME.Instance.AddOverlay(E.Value('mtr_wound_' + SurfType), ME.Instance.Scene.WorldToLocal(Position),
        ME.Instance.Scene.WorldToLocalDirection(-Direction), 20);
      if Tris > 0 then
        WritelnLog('Doom3World', 'Wound %s on %s (%d triangles, %d overlays)',
          [E.Value('mtr_wound_' + SurfType), E.Name, Tris, ME.Instance.OverlayCount]);
    end;
  end;
  { idGameLocal::BloodSplat: a random mtr_splat_<type>* decal on the surface
    up to 64 behind the wound, along the shot, 32 to 64 wide }
  Splats := TStringList.Create;
  try
    if E <> nil then
      for I := 0 to E.Pairs.Count - 1 do
        if Copy(LowerCase(E.Pairs.Names[I]), 1, 10 + Length(SurfType)) = 'mtr_splat_' + SurfType then
          Splats.Add(E.Pairs.ValueFromIndex[I]);
    if (Splats.Count = 0) and (Def <> nil) then
      for I := 0 to Def.Count - 1 do
        if Copy(LowerCase(Def.Names[I]), 1, 10 + Length(SurfType)) = 'mtr_splat_' + SurfType then
          Splats.Add(Def.ValueFromIndex[I]);
    if (Splats.Count > 0) and not Direction.IsZero then
    begin
      Dir := -Direction.Normalize;
      if WorldHit(Position, Dir, 64, HitDist, Normal) then
        AddDecal(Splats[Random(Splats.Count)], CgeToD3(Position + Dir * HitDist), CgeToD3(Normal),
          32 + Random * 32);
    end;
  finally
    Splats.Free;
  end;
end;

function TD3Game.WoundSurfaceType(const E: TD3MapEntity; const Position, Direction: TVector3): String;
var
  ME: TD3ModelEntity;
  Scene: TCastleTransform;
  Shot, LocalOrigin, LocalDir, LocalHit: TVector3;
  MaterialName: String;
begin
  Result := '';
  if (E = nil) or Direction.IsZero then
    Exit;
  ME := FMap.FindModelEntity(E.Name);
  if (ME = nil) or (ME.Instance = nil) or (ME.Instance.Scene = nil) then
    Exit;
  Scene := ME.Instance.Scene;
  { the shot comes along -Direction: from 48 before the hit point (it is
    on the monster's box or its mesh) through it, as far again past it }
  Shot := -Direction.Normalize;
  LocalOrigin := Scene.WorldToLocal(Position - Shot * 48);
  LocalDir := Scene.WorldToLocalDirection(Shot);
  if LocalDir.IsZero then
    Exit;
  if ME.Instance.MaterialHit(LocalOrigin, LocalDir, 96 * LocalDir.Length, MaterialName, LocalHit) then
    Result := Decls.Material(MaterialName).SurfaceType;
end;

procedure TD3Game.PlaySoundAt(const ShaderName: String; const Position: TVector3);
var
  Snd: TCastleSound;
  T: TCastleTransform;
  Source: TCastleSoundSource;
  Playing: TCastlePlayingSoundSource;
begin
  Snd := SoundFromShader(ShaderName);
  if Snd = nil then
    Exit;
  { a transform kept with the script sounds' ones (freed with the map);
    in another area it plays from the portal its sound comes through }
  T := NewSoundAnchor(nil, Position, ShaderName);
  Source := TCastleSoundSource.Create(T);
  T.AddBehavior(Source);
  UpdateSoundAnchor(Source);
  Playing := TCastlePlayingSoundSource.Create(nil);
  Playing.Sound := Snd;
  Playing.FreeOnStop := True;
  Source.Play(Playing);
  NoteShakes(ShaderName, Position, Snd.Duration);
end;

function TD3Game.MuzzlePosition(const A: TD3Actor; const JointName: String): TVector3;
begin
  { from the joint (the gun, the hand), else the chest }
  if (JointName <> '') and A.Model.Instance.JointPosition(JointName, Result) then
    Result := A.Model.Instance.Scene.LocalToWorld(Result)
  else
    Result := A.Model.Holder.Translation + Vector3(0, 48, 0);
end;

function TD3Game.CreateMissile(const A: TD3Actor; const JointName: String): TD3Projectile;
begin
  { idAI::CreateProjectile keeps the one it holds }
  if A.Missile <> nil then
  begin
    A.Missile.HeldJoint := JointName;
    Exit(A.Missile);
  end;
  Result := SpawnProjectile(A.Model.Entity.Value('def_projectile'), A.Model.Entity.Name,
    MuzzlePosition(A, JointName), TVector3.Zero);
  if Result = nil then
    Exit;
  Result.HeldBy := A;
  Result.HeldJoint := JointName;
  A.Missile := Result;
end;

procedure TD3Game.LaunchProjectile(const P: TD3Projectile; const From, Dir: TVector3);
var
  D: TVector3;
begin
  P.HeldBy := nil;
  P.Position := From;
  P.Speed := P.LaunchSpeed;
  P.Velocity := Dir.Normalize * P.Speed;
  D := CgeToD3(Dir);
  P.Pitch := D3DirPitch(D);
  P.Yaw := D3DirYaw(D);
  if P.Visual <> nil then
    P.Visual.Translation := From;
  Inc(ProjectilesLaunched);
end;

function TD3Game.LaunchMissile(const A: TD3Actor; const JointName: String;
  const AtPlayer, HasTarget: Boolean; const TargetPos: TVector3;
  const ClampToCone: Boolean): TD3Projectile;
var
  E: TD3MapEntity;
  Def: TStringList;
  DefName: String;
  From, Target, Dir, Fwd, Right, Up, D: TVector3;
  Speed, Gravity, Accuracy, Cone, SpreadRad, Dist, H, V2, Root, Angle, Pitch, Yaw, T, Spin: Single;
  Count, I: Integer;
  Aim: Boolean;
begin
  Result := nil;
  E := A.Model.Entity;
  DefName := E.Value('def_projectile');
  Def := Decls.EntityDef(DefName);
  if Def = nil then
    Exit;
  From := MuzzlePosition(A, JointName);
  Aim := True;
  if AtPlayer and A.HasEnemy and not PlayerDead then
    Target := FPlayerEye - Vector3(0, 20, 0)
  else
  if HasTarget then
    Target := TargetPos
  else
    Aim := False;
  { idProjectile's speed is the length of its velocity }
  Speed := ParseVector3(Def.Values['velocity'], Vector3(500, 0, 0)).Length;
  if Speed <= 0 then
    Speed := 500;
  Gravity := StrToFloatDef(Def.Values['gravity'], 0, DefaultFormatSettings);
  if Aim then
  begin
    Dir := (Target - From).Normalize;
    if Gravity > 0 then
    begin
      { the lower arc that reaches the target, if there's one }
      Dist := Sqrt(Sqr(Target.X - From.X) + Sqr(Target.Z - From.Z));
      H := Target.Y - From.Y;
      V2 := Sqr(Speed);
      Root := Sqr(V2) - Gravity * (Gravity * Sqr(Dist) + 2 * H * V2);
      if (Root >= 0) and (Dist > 1) then
      begin
        Angle := ArcTan((V2 - Sqrt(Root)) / (Gravity * Dist));
        Dir := Vector3(Target.X - From.X, 0, Target.Z - From.Z).Normalize * Cos(Angle) +
          Vector3(0, Sin(Angle), 0);
      end;
    end;
    D := CgeToD3(Dir);
    Pitch := D3DirPitch(D);
    Yaw := D3DirYaw(D);
  end else
  begin
    Pitch := 0;
    Yaw := A.Yaw;
  end;
  { idAI::LaunchProjectile: the aim wobbles (sine based, so tracers look
    less random), the yaw kept within attack_cone of its facing }
  Accuracy := E.FloatValue('attack_accuracy', 7);
  T := FTime + A.Handle * 0.497;
  Pitch := Pitch + Sin(T * 5.1) * Accuracy;
  Yaw := Yaw + Sin(T * 6.7) * Accuracy;
  if ClampToCone then
  begin
    Cone := E.FloatValue('attack_cone', 70);
    Yaw := A.Yaw + EnsureRange(Normalize180(Yaw - A.Yaw), -Cone, Cone);
  end;
  Fwd := D3Forward(Pitch, Yaw);
  Right := D3Forward(0, Yaw - 90);
  Up := TVector3.CrossProduct(Right, Fwd).Normalize;
  SpreadRad := DegToRad(E.FloatValue('projectile_spread', 0));
  Count := Max(1, E.IntValue('num_projectiles', 1));
  for I := 1 to Count do
  begin
    { each one spread within projectile_spread degrees }
    Angle := Sin(SpreadRad * Random);
    Spin := 2 * Pi * Random;
    D := (Fwd + Up * (Angle * Sin(Spin)) - Right * (Angle * Cos(Spin))).Normalize;
    { the one it holds goes first }
    if A.Missile <> nil then
    begin
      Result := A.Missile;
      A.Missile := nil;
    end else
      Result := SpawnProjectile(DefName, E.Name, From, TVector3.Zero);
    if Result = nil then
      Exit;
    Result.SeeksPlayer := A.HasEnemy;
    LaunchProjectile(Result, From, D3ToCge(D));
  end;
end;

function TD3Game.LaunchMissileFrom(const A: TD3Actor; const Origin, Angles: TVector3): TD3Projectile;
begin
  if A.Missile <> nil then
  begin
    Result := A.Missile;
    A.Missile := nil;
  end else
    Result := SpawnProjectile(A.Model.Entity.Value('def_projectile'), A.Model.Entity.Name,
      D3ToCge(Origin), TVector3.Zero);
  if Result = nil then
    Exit;
  Result.SeeksPlayer := A.HasEnemy;
  LaunchProjectile(Result, D3ToCge(Origin), D3ToCge(D3Forward(Angles.X, Angles.Y)));
end;

function TD3Game.ActorTestMelee(const A: TD3Actor): Boolean;
var
  Pos, Feet: TVector3;
  Height: Single;
begin
  Result := False;
  if not A.HasEnemy or PlayerDead or (A.MeleeRange <= 0) then
    Exit;
  { its box grown by melee_range touches the player's box }
  Height := 72;
  if A.Monster <> nil then
    Height := A.Monster.Height;
  Pos := CgeToD3(A.Model.Holder.Translation);
  Feet := CgeToD3(PlayerFeet);
  if (Abs(Feet.X - Pos.X) > A.MeleeRange + PlayerRadius) or
     (Abs(Feet.Y - Pos.Y) > A.MeleeRange + PlayerRadius) or
     (Feet.Z > Pos.Z + Height + 4) or (Feet.Z + PlayerBodyHeight < Pos.Z - 4) then
    Exit;
  Result := ActorCanSeePlayer(A, False);
end;

procedure TD3Game.ActorDirectDamage(const A: TD3Actor; const ADamageDefName: String);
var
  Def: TStringList;
  Damage: Integer;
  Kick, KickDir: TVector3;
  Yaw: Single;
  DamageDefName: String;
begin
  { a copy: the caller may pass A.Attack itself, a const parameter doesn't
    hold the string, and clearing A.Attack below would free it under us
    (freed memory used: heap corruption, crashes much later) }
  DamageDefName := ADamageDefName;
  { idAI::DirectDamage ends a multiframe attack }
  A.Attack := '';
  Def := Decls.EntityDef(DamageDefName);
  if (Def = nil) or PlayerDead then
    Exit;
  Damage := StrToIntDef(Def.Values['damage'], 10);
  if Def.Values['snd_hit'] <> '' then
    PlaySoundAt(Def.Values['snd_hit'], FPlayerEye);
  { idAI::DirectDamage / AttackMelee: the force is the def's "kickDir"
    turned by the monster's view (x forward, y left): Bernie's right hand
    pushes the player to his left; a def without one pushes away from the
    monster (env CD3_MELEE_KICKDIR=0: always away) }
  Kick := Vector3(0, 0, 0);
  if (Def.Values['kickDir'] <> '') and MeleeKickDir then
  begin
    KickDir := ParseVector3(Def.Values['kickDir'], TVector3.Zero);
    Yaw := DegToRad(A.Yaw);
    Kick := D3ToCge(Vector3(
      KickDir.X * Cos(Yaw) - KickDir.Y * Sin(Yaw),
      KickDir.X * Sin(Yaw) + KickDir.Y * Cos(Yaw),
      KickDir.Z));
  end else
    Kick := FPlayerEye - A.Model.Holder.Translation;
  DamagePlayerByMonster(Damage, DamageDefName, Kick);
  WritelnLog('Doom3World', '%s hits the player (%s, %d)', [A.Model.Entity.Name, DamageDefName, Damage]);
end;

function TD3Game.ActorAttackMelee(const A: TD3Actor; const DamageDefName: String): Boolean;
var
  ToPlayer: TVector3;
begin
  { idAI::AttackMelee: hits the player in reach (a bit more than the
    melee range, the swing reaches) }
  ToPlayer := CgeToD3(FPlayerEye) - CgeToD3(A.Model.Holder.Translation);
  Result := A.HasEnemy and not PlayerDead and
    (Sqrt(Sqr(ToPlayer.X) + Sqr(ToPlayer.Y)) <= (A.MeleeRange + PlayerRadius) * 1.5);
  if Result then
    ActorDirectDamage(A, DamageDefName);
end;

function TD3Game.SpawnProjectile(const DefName, Owner: String; const From, Velocity: TVector3): TD3Projectile;
var
  Def, DamageDef: TStringList;
  Ball: TCastleSphere;
  D, Rnd: TVector3;

  function DefBool(const Key: String): Boolean;
  begin
    { idProjectile reads them as bools: a missing key is false }
    Result := StrToIntDef(Def.Values[Key], 0) <> 0;
  end;

  function DefFloat(const Key: String; const Default: Single): Single;
  begin
    Result := StrToFloatDef(Def.Values[Key], Default, DefaultFormatSettings);
  end;

begin
  Result := nil;
  Def := Decls.EntityDef(DefName);
  if Def = nil then
    Exit;
  Result := TD3Projectile.Create;
  Result.Position := From;
  Result.Velocity := Velocity;
  Result.LaunchSpeed := ParseVector3(Def.Values['velocity'], Vector3(500, 0, 0)).Length;
  Result.Speed := Velocity.Length;
  D := CgeToD3(Velocity);
  Result.Pitch := D3DirPitch(D);
  Result.Yaw := D3DirYaw(D);
  Result.Gravity := DefFloat('gravity', 0);
  Result.Fuse := DefFloat('fuse', 4);
  Result.DefName := DefName;
  Result.DetonateOnFuse := DefBool('detonate_on_fuse');
  Result.DetonateOnWorld := DefBool('detonate_on_world');
  Result.DetonateOnActor := DefBool('detonate_on_actor');
  Result.Bounce := DefFloat('bounce', 0);
  { idGuidedProjectile::Launch }
  Result.Guided := SameText(Def.Values['spawnclass'], 'idGuidedProjectile');
  Result.TurnMax := DefFloat('turn_max', 180);
  Result.ClampDist := Max(1, DefFloat('clamp_dist', 256));
  Rnd := ParseVector3(Def.Values['random'], Vector3(15, 15, 0));
  Result.RandomScale := Vector2(Rnd.X, Rnd.Y);
  Result.BurstMode := DefBool('burstMode');
  Result.BurstDist := DefFloat('burstDist', 64);
  Result.BurstVelocity := DefFloat('burstVelocity', 1.25);
  Result.Radius := Max(2, ParseVector3(Def.Values['maxs'], Vector3(1, 1, 1)).X);
  Result.Damage := 10;
  Result.DamageDefName := Def.Values['def_damage'];
  Result.SplashDefName := Def.Values['def_splash_damage'];
  DamageDef := Decls.EntityDef(Def.Values['def_damage']);
  if DamageDef <> nil then
  begin
    Result.Damage := StrToIntDef(DamageDef.Values['damage'], Result.Damage);
    Result.Push := StrToFloatDef(DamageDef.Values['push'], 0, DefaultFormatSettings);
  end;
  DamageDef := Decls.EntityDef(Def.Values['def_splash_damage']);
  if DamageDef <> nil then
  begin
    Result.SplashDamage := StrToIntDef(DamageDef.Values['damage'], 0);
    Result.SplashRadius := StrToFloatDef(DamageDef.Values['radius'], 0, DefaultFormatSettings);
    Result.SplashPush := StrToFloatDef(DamageDef.Values['push'], 0, DefaultFormatSettings);
  end;
  Result.Owner := Owner;
  Result.ExplodeSound := Def.Values['snd_explode'];
  Result.DetonateModel := Def.Values['model_detonate'];
  Result.DetonateSmoke := Def.Values['smoke_detonate'];
  Result.DetonateDecal := Def.Values['mtr_detonate'];
  Result.DecalSize := DefFloat('decal_size', 6);
  if Def.Values['smoke_fly'] <> '' then
  begin
    Result.Trail := AddEmitter(Def.Values['smoke_fly'], CgeToD3(From),
      AxisFromDirection(CgeToD3(Velocity)), False, Owner + ' smoke_fly');
    { kept while the projectile points at it: a smoke with a finite number
      of cycles was freed when it finished, and the projectile went on
      writing its place into the freed emitter (heap corruption: a crash
      minutes later, in game/hell1 when a casing's scene was freed) }
    if Result.Trail <> nil then
      Result.Trail.Persistent := True;
  end;
  if DefFloat('light_radius', 0) > 0 then
  begin
    { a glowing ball in the light's color (the particles are item 7) }
    Ball := TCastleSphere.Create(nil);
    Ball.Radius := Result.Radius * 1.5;
    Ball.Material := pmUnlit;
    Ball.Color := Vector4(ParseVector3(Def.Values['light_color'], Vector3(1, 0.7, 0.2)), 1);
    Ball.Collides := False;
    Ball.Pickable := False;
    Ball.CastShadows := False;
    Ball.Translation := From;
    FMap.Add(Ball);
    Result.Visual := Ball;
    { idProjectile's light (the ball only shows where it is) }
    Result.LightOffset := ParseVector3(Def.Values['light_offset'], TVector3.Zero);
    Result.LightRadius := DefFloat('light_radius', 0);
    Result.Light := NewProjectileLight(Def.Values['mtr_light_shader'],
      ParseVector3(Def.Values['light_color'], Vector3(1, 1, 1)), DefFloat('light_radius', 0), CgeToD3(From));
  end;
  if DefFloat('explode_light_radius', 0) > 0 then
  begin
    Result.ExplodeLightShader := Def.Values['mtr_explode_light_shader'];
    Result.ExplodeLightColor := ParseVector3(Def.Values['explode_light_color'], Vector3(1, 1, 1));
    Result.ExplodeLightRadius := DefFloat('explode_light_radius', 0);
    { idProjectile::Explode's default }
    Result.ExplodeLightFade := DefFloat('explode_light_fadetime', 0.5);
  end;
  FProjectiles.Add(Result);
end;

procedure TD3Game.SplashDamage(const P: TD3Projectile);
var
  Back: TVector3;
begin
  Back := P.Position;
  if not P.Velocity.IsZero then
    Back := Back - P.Velocity.Normalize * 2;
  RadiusDamage(P.Position, Back, P.SplashDamage, P.SplashRadius, P.Owner, P.SplashDefName);
  if P.FromPlayer and (P.SplashDamage > 0) and (P.SplashRadius > 0) then
    MonsterSplash(P.Position, P.SplashDamage, P.SplashRadius, P.SplashDefName);
  if (P.SplashPush > 0) and (P.SplashRadius > 0) then
    PushMoveablesInRadius(P.Position, P.SplashRadius, P.SplashPush);
  DamageMiscInRadius(P.Position, P.SplashRadius, P.SplashDamage, P.SplashDefName, nil);
end;

procedure TD3Game.PushMoveablesInRadius(const Position: TVector3; const Radius, Push: Single);
var
  M: TD3Moveable;
  Center, Dir: TVector3;
begin
  { idGameLocal::RadiusPush: everything in the radius, away from the
    explosion and up, by the full push }
  for M in FMoveables do
  begin
    if M.Brush.Hidden or (M.Brush.Scene = nil) or (FindBinding(M.Brush.Scene) <> nil) then
      Continue;
    Center := M.Brush.Scene.BoundingBox.Center;
    if (Center - Position).Length > Radius then
      Continue;
    Dir := CgeToD3(Center - Position);
    if Dir.IsZero then
      Dir := Vector3(0, 0, 1)
    else
      Dir := Dir.Normalize;
    Dir.Z := Dir.Z + 1;
    M.Velocity := M.Velocity + Dir * (Push / M.Mass);
    M.AtRest := False;
    WritelnLog('Doom3World', '%s pushed by a splash (%.0f units/s)', [M.Brush.Entity.Name, (Dir * (Push / M.Mass)).Length]);
  end;
end;

procedure TD3Game.MonsterSplash(const Position: TVector3; const Damage: Integer; const Radius: Single;
  const DamageDefName: String);
var
  Mon: TD3Monster;
  Dist: Single;
  Amount: Integer;
begin
  { idGameLocal::RadiusDamage on monsters: by the distance to their box,
    seen from the explosion }
  for Mon in FMonsters do
  begin
    if (Mon.State = msDead) or not Mon.Model.Holder.Exists then
      Continue;
    Dist := Max(0, (Mon.Center - Position).Length - Mon.Radius);
    if (Dist >= Radius) or not CanSee(Position, Mon.Center) then
      Continue;
    Amount := Round(Damage * (1 - Dist / Radius));
    if Amount > 0 then
    begin
      WritelnLog('Doom3World', 'Splash of the player hits %s (%d)', [Mon.Model.Entity.Name, Amount]);
      DamageMonster(Mon, Amount, DamageDefName, Mon.Center - Position);
    end;
  end;
end;

procedure TD3Game.RadiusDamage(const Position, Back: TVector3; const Damage: Integer;
  const Radius: Single; const Owner: String; const SplashDefName: String);
const
  { the player's box (idPlayer's bounds: 32 wide, PlayerBodyHeight high
    on its feet) }
  PlayerHalfWidth = 16;
var
  PlayerHeight: Single;
  Feet, Closest, Center, ToPlayer: TVector3;
  Dist, HitDist: Single;
  Amount: Integer;
begin
  if (Damage <= 0) or (Radius <= 0) or PlayerDead then
    Exit;
  PlayerHeight := PlayerBodyHeight;
  { the distance to the player's box (zero inside it) }
  Feet := PlayerFeet;
  Closest := Vector3(
    EnsureRange(Position.X, Feet.X - PlayerHalfWidth, Feet.X + PlayerHalfWidth),
    EnsureRange(Position.Y, Feet.Y, Feet.Y + PlayerHeight),
    EnsureRange(Position.Z, Feet.Z - PlayerHalfWidth, Feet.Z + PlayerHalfWidth));
  Dist := (Closest - Position).Length;
  if Dist >= Radius then
    Exit;
  { idEntity::CanDamage: nothing solid in between (from just off the
    surface it hit, to the player's center) }
  Center := Feet + Vector3(0, PlayerHeight / 2, 0);
  ToPlayer := Center - Back;
  if (ToPlayer.Length > 1) and
    (FMap.World.WorldRayCast(Back, ToPlayer.Normalize, HitDist) <> nil) and
    (HitDist < ToPlayer.Length - PlayerHalfWidth) then
    Exit;
  Amount := Round(Damage * (1 - Dist / Radius));
  if Amount <= 0 then
    Exit;
  if Owner = 'player' then
    DamagePlayer(Amount, SplashDefName, Center - Position)
  else
    DamagePlayerByMonster(Amount, SplashDefName, Center - Position);
  WritelnLog('Doom3World', 'Splash of %s hits the player (%d)', [Owner, Amount]);
end;

procedure TD3Game.UpdateProjectiles(const SecondsPassed: Single);
var
  I: Integer;
  P: TD3Projectile;
  NewPos, Step, Feet, Normal, Pos, Seek, Nose, Dir, Vel: TVector3;
  Len, HitDist, Dist, Frac, DPitch, DYaw, MaxTurn: Single;
  Detonate, HitPlayer, Bounced, HitWorld: Boolean;
  HitMonster: TD3Monster;

  procedure Remove;
  begin
    if (P.HeldBy <> nil) and (P.HeldBy.Missile = P) then
      P.HeldBy.Missile := nil;
    if P = FGrabbedProjectile then
      FGrabbedProjectile := nil;
    { its trail fades out by itself }
    if P.Trail <> nil then
    begin
      P.Trail.Stopped := True;
      P.Trail.Persistent := False;
    end;
    FProjectiles.Delete(I);
  end;

begin
  Feet := PlayerFeet;
  for I := FProjectiles.Count - 1 downto 0 do
  begin
    P := FProjectiles[I];
    { held by the player's weapon (createProjectile) until launched }
    if P.HeldByWeapon <> nil then
    begin
      if (P.HeldByWeapon <> FWeapon) or (FWeapon.Holder = nil) or not FWeapon.Holder.Exists then
        P.Position := FPlayerEye
      else
        P.Position := BarrelPosition(FWeapon);
      if P.Visual <> nil then
        P.Visual.Translation := P.Position;
      UpdateTrail(P);
      Continue;
    end;
    { held in a monster's hand (create_missile) until launched }
    if P.HeldBy <> nil then
    begin
      if not P.HeldBy.Thinking or not P.HeldBy.Model.Holder.Exists or
         ((P.HeldBy.Monster <> nil) and (P.HeldBy.Monster.State = msDead)) then
        Remove
      else
      begin
        P.Position := MuzzlePosition(P.HeldBy, P.HeldJoint);
        if P.Visual <> nil then
          P.Visual.Translation := P.Position;
        UpdateTrail(P);
      end;
      Continue;
    end;
    P.Fuse := P.Fuse - SecondsPassed;
    if P.Fuse <= 0 then
    begin
      if P.DetonateOnFuse then
      begin
        if P.ExplodeSound <> '' then
          PlaySoundAt(P.ExplodeSound, P.Position);
        SplashDamage(P);
        ExplodeParticles(P, False, TVector3.Zero);
      end;
      Remove;
      Continue;
    end;
    { in the grabber: where UpdateGrabber puts it (its fuse runs on) }
    if P = FGrabbedProjectile then
    begin
      if P.Visual <> nil then
        P.Visual.Translation := P.Position;
      UpdateTrail(P);
      Continue;
    end;
    { idGuidedProjectile::Think: turn towards the player's eyes }
    if P.Guided and not P.UnGuided and (P.Speed > 0) then
    begin
      Pos := CgeToD3(P.Position);
      if P.SeeksPlayer and not PlayerDead then
        Seek := CgeToD3(FPlayerEye) - Vector3(0, 0, 12)
      else
        Seek := Pos + CgeToD3(P.Velocity) * 2;
      if FTime >= P.RandomTime then
      begin
        P.RandomAngles := Vector2(P.RandomScale.X * (Random * 2 - 1), P.RandomScale.Y * (Random * 2 - 1));
        P.RandomTime := FTime + 0.2;
      end;
      Nose := Pos + D3Forward(P.Pitch, P.Yaw) * 10;
      Dir := Seek - Nose;
      Dist := Dir.Length;
      if Dist > 0.01 then
      begin
        { more accurate as it gets closer }
        Frac := Min(1, Dist / P.ClampDist);
        DPitch := Normalize180(D3DirPitch(Dir) - P.Pitch + P.RandomAngles.X * Frac);
        DYaw := Normalize180(D3DirYaw(Dir) - P.Yaw + P.RandomAngles.Y * Frac);
        { turn_max is per second (idGuidedProjectile: per 1/60 s tick) }
        MaxTurn := P.TurnMax * SecondsPassed;
        P.Pitch := P.Pitch + EnsureRange(DPitch, -MaxTurn, MaxTurn);
        P.Yaw := P.Yaw + EnsureRange(DYaw, -MaxTurn, MaxTurn);
        Vel := D3Forward(P.Pitch, P.Yaw) * P.Speed;
        if P.BurstMode and (Dist < P.BurstDist) then
        begin
          P.UnGuided := True;
          Vel := Vel * P.BurstVelocity;
        end;
        P.Velocity := D3ToCge(Vel);
      end;
    end;
    if not P.Resting then
      P.Velocity.Y := P.Velocity.Y - P.Gravity * SecondsPassed;
    Step := P.Velocity * SecondsPassed;
    NewPos := P.Position + Step;
    Len := Step.Length;
    Detonate := False;
    HitPlayer := False;
    Bounced := False;
    HitWorld := False;
    { a monster (the player's projectiles) }
    if P.FromPlayer and (Len > 0) then
    begin
      HitMonster := RayMonster(P.Position, Step, Len + P.Radius, Dist);
      { not through walls }
      if (HitMonster <> nil) and WorldHit(P.Position, Step / Len, Min(Dist, Len), HitDist, Normal) then
        HitMonster := nil;
      if HitMonster <> nil then
      begin
        WritelnLog('Doom3World', 'Projectile of the player hits %s (%d)', [HitMonster.Model.Entity.Name, P.Damage]);
        NewPos := P.Position + Step * (Min(Dist, Len) / Len);
        DamageMonsterAt(HitMonster, P.Damage, P.DamageDefName, P.Velocity, NewPos, True);
        EmitWound(HitMonster.Model.Entity, HitMonster.Model.EntityDef, NewPos, -P.Velocity);
        Detonate := True;
        HitPlayer := True;
      end;
    end;
    { the player }
    if not P.FromPlayer and not PlayerDead and (Len > 0) and
       (SegmentToPlayerDistance(P.Position, NewPos, Feet, FPlayerEye) <= P.Radius + PlayerRadius) then
    begin
      if P.DetonateOnActor then
      begin
        DamagePlayerByMonster(P.Damage, P.DamageDefName, P.Velocity);
        WritelnLog('Doom3World', 'Projectile of %s hits the player (%d)', [P.Owner, P.Damage]);
        EmitWound(nil, FPlayerDef, P.Position, -P.Velocity);
        Detonate := True;
        HitPlayer := True;
      end else
      begin
        { bounces off (grenades): away from the player's axis }
        Normal := P.Position - Vector3(FPlayerEye.X, EnsureRange(P.Position.Y, Feet.Y, FPlayerEye.Y), FPlayerEye.Z);
        if Normal.IsZero then
          Normal := -Step;
        Normal := Normal.Normalize;
        if TVector3.DotProduct(P.Velocity, Normal) < 0 then
          P.Velocity := (P.Velocity - Normal * (2 * TVector3.DotProduct(P.Velocity, Normal))) * P.Bounce;
        NewPos := P.Position;
        Bounced := True;
      end;
    end;
    { the world }
    if not Detonate and not Bounced and (Len > 0) and WorldHit(P.Position, Step / Len, Len, HitDist, Normal) then
    begin
      NewPos := P.Position + Step * (HitDist / Len);
      { a moveable: pushed along the shot (idProjectile::Collide's
        ApplyImpulse of the damage def's "push") }
      if P.Push > 0 then
        PushMoveableAt(NewPos, P.Velocity.Normalize * P.Push);
      { glass, barrels, damagables }
      if P.FromPlayer then
        DamageMiscAt(NewPos, P.Damage, P.DamageDefName);
      if P.DetonateOnWorld then
      begin
        Detonate := True;
        HitWorld := True;
      end else
      begin
        { idPhysics_RigidBody bounce: reflected, keeping Bounce of the speed }
        P.Velocity := (P.Velocity - Normal * (2 * TVector3.DotProduct(P.Velocity, Normal))) * P.Bounce;
        NewPos := NewPos + Normal * 0.5;
        { at rest on a floor: no more falling through it }
        P.Resting := (P.Velocity.Length < 20) and (Normal.Y > 0.7);
        if P.Resting then
          P.Velocity := TVector3.Zero;
      end;
    end;
    P.Position := NewPos;
    if P.Visual <> nil then
      P.Visual.Translation := NewPos;
    UpdateTrail(P);
    if Detonate then
    begin
      if P.ExplodeSound <> '' then
        PlaySoundAt(P.ExplodeSound, P.Position);
      ExplodeParticles(P, HitWorld, Normal);
      { RadiusDamage ignores the one hit directly }
      if not HitPlayer then
        SplashDamage(P);
      Remove;
    end;
  end;
  UpdateProjectileLights;
end;

function TD3Game.ActorCanSeePlayer(const A: TD3Actor; const UseFov: Boolean;
  const KnownEnemy: Boolean): Boolean;
var
  Eye, ToPlayer: TVector3;
  Angle: Single;
begin
  Result := False;
  if (PlayerHiddenFromAI and not KnownEnemy) or PlayerDead or not A.Model.Holder.Exists then
    Exit;
  Eye := A.Model.Holder.Translation + Vector3(0, 64, 0);
  ToPlayer := FPlayerEye - Eye;
  if ToPlayer.Length > MonsterSightRange then
    Exit;
  if UseFov then
  begin
    { in front of it (a 180 degree field of view, idAI's default fov) }
    Angle := RadToDeg(ArcTan2(-ToPlayer.Z, ToPlayer.X)) - A.Yaw;
    Angle := Angle - 360 * Floor((Angle + 180) / 360);
    if Abs(Angle) > 90 then
      Exit;
  end;
  Result := CanSee(Eye, FPlayerEye);
end;

procedure TD3Game.ActorDamaged(const A: TD3Actor; const Killed, Pain: Boolean);
begin
  if not A.Thinking then
    Exit;
  { the attacker becomes its enemy }
  A.HasEnemy := not NoTarget;
  if Pain or Killed then
  begin
    A.SetFlag('AI_PAIN', 1);
    A.PainFrames := 1;
  end;
  if Killed then
  begin
    { idAI::Killed: AI_DEAD, then the state_Killed state }
    A.SetFlag('AI_DEAD', 1);
    A.Moving := False;
    A.ChaseEnemy := False;
    A.MoveDirect := False;
    { idAI::Killed: MOVETYPE_DEAD; one that flew falls }
    if (A.MoveType = MoveTypeFly) and (A.Monster <> nil) and
      A.Monster.Model.Holder.Exists then
    begin
      A.Monster.Falling := True;
      A.Monster.FallSpeed := 0;
    end;
    A.MoveType := MoveTypeDead;
    A.Velocity := TVector3.Zero;
    A.IdealFunction := A.Obj.Typ.FindMethodToRun('state_Killed');
    A.IdealName := 'state_Killed';
    A.HasIdeal := True;
    { idActor::SetState: the state is state_Killed at once (getState, the
      census), even for a dormant one whose thread runs it later }
    A.StateName := 'state_Killed';
  end;
end;

procedure TD3Game.ActorFrameCommand(const Sender: TD3Md5Instance; const Command: String);
var
  A, Found: TD3Actor;
  Chan: Integer;
  Cmd, Arg, Shader: String;
  Target: TD3MapEntity;
  F: TD3ScriptFunction;
begin
  Found := nil;
  for A in FActors do
    if (A.Model.Instance = Sender) or (A.Model.HeadInstance = Sender) then
      Found := A;
  if (Found = nil) or not Found.Thinking then
    Exit;
  A := Found;
  Cmd := LowerCase(Copy(Command, 1, Pos(' ', Command + ' ') - 1));
  Arg := Trim(Copy(Command, Length(Cmd) + 2, MaxInt));
  if Copy(Cmd, 1, 5) = 'sound' then
  begin
    { sound, sound_voice, sound_body...: a snd_ key of the entity, or a
      sound shader }
    Shader := A.Model.Entity.Value(Arg);
    if Shader = '' then
      Shader := Arg;
    { idAnimBlend::CallFrameCommands: sound_voice on SND_CHANNEL_VOICE (so
      the script's stopSound ends a line), sound_body on BODY... }
    if Cmd = 'sound_voice' then
      Chan := 1
    else
    if Cmd = 'sound_voice2' then
      Chan := 2
    else
    if Cmd = 'sound_body' then
      Chan := 3
    else
    if Cmd = 'sound_body2' then
      Chan := 4
    else
    if Cmd = 'sound_body3' then
      Chan := 5
    else
    if Cmd = 'sound_weapon' then
      Chan := 6
    else
    if Cmd = 'sound_item' then
      Chan := 7
    else
      Chan := 0;
    StartScriptSound(A.Handle, Shader, Chan);
    if Chan in [1, 2] then
      WritelnLog('Doom3World', '%s says %s', [A.Model.Entity.Name, Shader]);
  end else
  if Cmd = 'fx' then
  begin
    { fx <fx decl> [joint]: an FX at the joint (else at the chest) }
    Shader := Copy(Arg, 1, Pos(' ', Arg + ' ') - 1);
    StartFx(Shader, CgeToD3(MuzzlePosition(A, Trim(Copy(Arg, Length(Shader) + 2, MaxInt)))),
      A.Model.Entity.Rotation, A.Model.Entity);
  end else
  if Cmd = 'create_missile' then
    { a projectile in its hand until launch_missile (hell knights) }
    CreateMissile(A, Arg)
  else
  if Cmd = 'launch_missile' then
    { idAI::Event_AttackMissile: at the enemy, within the attack cone }
    LaunchMissile(A, Arg, True, False, TVector3.Zero, True)
  else
  if Cmd = 'fire_missile_at_target' then
  begin
    { <joint> <entity>: at that entity, not clamped to the attack cone }
    Target := FindEntity(Trim(Copy(Arg, Pos(' ', Arg + ' ') + 1, MaxInt)));
    Arg := Copy(Arg, 1, Pos(' ', Arg + ' ') - 1);
    if Target <> nil then
      LaunchMissile(A, Arg, False, True, D3ToCge(Target.Origin), False)
    else
      LaunchMissile(A, Arg, False, False, TVector3.Zero, False);
  end else
  if Cmd = 'attack_begin' then
    { a multiframe melee attack: touching the player hurts it once }
    A.Attack := Arg
  else
  if Cmd = 'attack_end' then
    A.Attack := ''
  else
  if Cmd = 'direct_damage' then
  begin
    { the enemy, when in melee reach }
    if ActorTestMelee(A) then
      ActorDirectDamage(A, Arg);
  end else
  if Cmd = 'call' then
  begin
    { a method of its script object, in a thread of its own }
    F := A.Obj.Typ.FindMethodToRun(Arg);
    if F <> nil then
      FScript.StartThread(F, A.Handle);
  end else
  if Cmd = 'trigger' then
  begin
    if FindEntity(Arg) <> nil then
      Activate(FindEntity(Arg));
  end else
  if Cmd = 'melee' then
    ActorAttackMelee(A, Arg);
end;

procedure TD3Game.AnimatedFrameCommand(const Sender: TD3Md5Instance; const Command: String);
var
  A, Found: TD3Animated;
  Cmd, Arg, Shader: String;
  OldLate: Single;
begin
  Found := nil;
  for A in FAnimated do
    if (A.Model.Instance = Sender) or (A.Model.HeadInstance = Sender) then
      Found := A;
  if Found = nil then
    Exit;
  A := Found;
  Cmd := LowerCase(Copy(Command, 1, Pos(' ', Command + ' ') - 1));
  Arg := Trim(Copy(Command, Length(Cmd) + 2, MaxInt));
  if Cmd = 'trigger' then
  begin
    if FindEntity(Arg) <> nil then
      Activate(FindEntity(Arg));
  end else
  if Copy(Cmd, 1, 5) = 'sound' then
  begin
    Shader := A.Model.Entity.Value(Arg);
    if Shader = '' then
      Shader := Arg;
    PlaySoundAt(Shader, D3ToCge(EntityOriginNow(A.Model.Entity)));
  end else
  if Cmd = 'fx' then
  begin
    Shader := Copy(Arg, 1, Pos(' ', Arg + ' ') - 1);
    StartFx(Shader, EntityOriginNow(A.Model.Entity), A.Model.Entity.Rotation, A.Model.Entity);
  end else
  if Cmd = 'call' then
  begin
    { a global script function (idGameLocal::CallFrameCommand) }
    OldLate := FEventLate;
    if EventLateOn then
      FEventLate := Min(Sender.FrameCommandLate, 0.5);
    try
      CallScript(Arg, A.Model.Entity.Name);
    finally
      FEventLate := OldLate;
    end;
  end;
end;

procedure TD3Game.SpawnAnimated(const ME: TD3ModelEntity);
var
  A: TD3Animated;
  E: TD3MapEntity;
  Wait: Single;
begin
  E := ME.Entity;
  A := TD3Animated.Create;
  A.Model := ME;
  ME.Instance.OnFrameCommand := @AnimatedFrameCommand;
  A.NumAnims := E.IntValue('num_anims', 0);
  A.DoneTime := -1;
  A.ActivateTime := -1;
  { idAnimated::Spawn: "start_anim" loops, else the first frame of the anim }
  if E.Value('start_anim') <> '' then
    ME.Instance.PlayAnim(E.Value('start_anim'), True)
  else
  if A.NumAnims > 0 then
    ME.Instance.SetFrame(E.Value('anim1'), 1)
  else
  if E.Value('anim') <> '' then
    ME.Instance.SetFrame(E.Value('anim'), 1);
  Wait := E.FloatValue('wait', -1);
  if Wait >= 0 then
    A.ActivateTime := Wait;
  FAnimated.Add(A);
end;

function TD3Game.FindAnimated(const E: TD3MapEntity): TD3Animated;
begin
  for Result in FAnimated do
    if Result.Model.Entity = E then
      Exit;
  Result := nil;
end;

procedure TD3Game.PlayAnimatedAnim(const A: TD3Animated; const AnimName: String);
var
  Cycle: Integer;
begin
  { "cycle": plays (-1: forever) }
  Cycle := A.Model.Entity.IntValue('cycle', 1);
  if (A.NumAnims > 0) and (A.AnimIndex >= A.NumAnims) and
     A.Model.Entity.BoolValue('loop_last_anim') then
    Cycle := -1;
  if not A.Model.Instance.PlayAnim(AnimName, Cycle <> 1) then
  begin
    A.DoneTime := FTime;
    Exit;
  end;
  if Cycle < 0 then
    A.DoneTime := -1
  else
    A.DoneTime := FTime + A.Model.Instance.AnimLength * Max(1, Cycle);
  WritelnLog('Doom3World', 'Animated %s plays "%s"', [A.Model.Entity.Name, AnimName]);
end;

procedure TD3Game.PlayNextAnim(const A: TD3Animated);
var
  E: TD3MapEntity;
begin
  E := A.Model.Entity;
  if A.AnimIndex >= A.NumAnims then
  begin
    { the sequence is over: hide (and remove), or start again }
    A.Model.Hidden := True;
    A.Model.Holder.Exists := False;
    A.AnimIndex := 0;
    A.DoneTime := -1;
    Exit;
  end;
  A.Model.Hidden := False;
  A.Model.Holder.Exists := True;
  Inc(A.AnimIndex);
  PlayAnimatedAnim(A, E.Value('anim' + IntToStr(A.AnimIndex)));
end;

procedure TD3Game.SpawnCinematicAI(const ME: TD3ModelEntity);
var
  A: TD3Animated;
begin
  A := TD3Animated.Create;
  A.Model := ME;
  A.CinematicAI := True;
  A.NumAnims := ME.Entity.IntValue('num_cinematics', 0);
  A.DoneTime := -1;
  A.ActivateTime := -1;
  ME.Instance.OnFrameCommand := @AnimatedFrameCommand;
  if ME.HeadInstance <> nil then
    ME.HeadInstance.OnFrameCommand := @AnimatedFrameCommand;
  { idAI::Spawn hides it until its cinematic plays }
  ME.Hidden := True;
  ME.Holder.Exists := False;
  FAnimated.Add(A);
end;

procedure TD3Game.PlayCinematic(const A: TD3Animated);
var
  E: TD3MapEntity;
  AnimName: String;
begin
  E := A.Model.Entity;
  A.DoneTime := -1;
  if A.AnimIndex >= A.NumAnims then
  begin
    if not E.BoolValue('cinematic_no_hide') then
    begin
      A.Model.Hidden := True;
      A.Model.Holder.Exists := False;
    end;
    A.AnimIndex := 0;
    WritelnLog('Doom3World', 'Cinematic %s done', [E.Name]);
    ActivateTargets(E);
    Exit;
  end;
  A.Model.Hidden := False;
  A.Model.Holder.Exists := True;
  Inc(A.AnimIndex);
  AnimName := E.Value('anim' + IntToStr(A.AnimIndex));
  if AnimName = '' then
  begin
    WritelnWarning('Doom3World', 'Missing "anim%d" key on %s', [A.AnimIndex, E.Name]);
    Exit;
  end;
  PlayAnimatedAnim(A, AnimName);
  { the head plays its own animation of the same name (lip sync) }
  if A.Model.HeadInstance <> nil then
    A.Model.HeadInstance.PlayAnim(AnimName, False);
end;

procedure TD3Game.ActivateAnimated(const A: TD3Animated);
begin
  if A.CinematicAI then
  begin
    { idAI::Activate: the next anim (a sequence plays on by itself) }
    PlayCinematic(A);
    Exit;
  end;
  { idAnimated::Event_Activate / Event_Start }
  if A.NumAnims > 0 then
  begin
    PlayNextAnim(A);
    Exit;
  end;
  if A.Activated then
    Exit;
  A.Activated := True;
  A.Model.Hidden := False;
  A.Model.Holder.Exists := True;
  PlayAnimatedAnim(A, A.Model.Entity.Value('anim'));
end;

procedure TD3Game.AnimatedDone(const A: TD3Animated);
var
  E: TD3MapEntity;
  Index: Integer;
begin
  if A.CinematicAI then
  begin
    { idAI::Think: the anim done, the next one }
    PlayCinematic(A);
    Exit;
  end;
  { idAnimated::Event_AnimDone }
  E := A.Model.Entity;
  A.DoneTime := -1;
  Index := Max(1, A.AnimIndex);
  if (Index >= A.NumAnims) and E.BoolValue('remove') then
    RemoveEntity(E)
  else
  if E.BoolValue('auto_advance') then
    PlayNextAnim(A)
  else
    A.Activated := False;
  ActivateTargets(E);
end;

procedure TD3Game.UpdateAnimated;
var
  A: TD3Animated;
begin
  for A in FAnimated do
  begin
    if (A.ActivateTime >= 0) and (FTime >= A.ActivateTime) then
    begin
      A.ActivateTime := -1;
      ActivateAnimated(A);
    end;
    if (A.DoneTime >= 0) and (FTime >= A.DoneTime) then
      AnimatedDone(A);
  end;
end;

procedure TD3Game.StartCamera(const E: TD3MapEntity);
var
  Path: String;
  Anim: TD3CameraAnim;
begin
  FCameraAnim := nil;
  if E.Value('spawnclass') = 'idCameraAnim' then
  begin
    { "anim x" key of the entityDef: the file (x.camera = x.md5camera) }
    Path := D3CameraAnimPath(E.Value('anim ' + E.Value('anim')));
    if not FCameraAnims.TryGetValue(Path, Anim) then
    begin
      Anim := TD3CameraAnim.Create;
      if not Anim.LoadFromVfs(Path) then
      begin
        WritelnWarning('Doom3World', 'Camera anim "%s" of %s not found', [Path, E.Name]);
        FreeAndNil(Anim);
      end;
      FCameraAnims.Add(Path, Anim);
    end;
    if Anim = nil then
    begin
      { nothing to show: go on with what follows it }
      ActivateTargets(E);
      Exit;
    end;
    FCameraAnim := Anim;
    { the anim is in the map's space, moved by origin - old_origin }
    if E.HasKey('old_origin') then
      FCameraOffset := E.Origin - E.VectorValue('old_origin', TVector3.Zero)
    else
      FCameraOffset := TVector3.Zero;
    FCameraCycles := Max(1, E.IntValue('cycle', 1));
  end;
  FCameraEntity := E;
  FCameraStart := FTime;
  { started late (by a camera that ended in a long frame, through the
    pending firings, or a delayed relay): from the event's moment }
  if EventLateOn then
    FCameraStart := FTime - FEventLate;
  RemoveCinematicEnemies(E);
  if FCameraAnim <> nil then
    WritelnLog('Doom3World', 'Cinematic camera %s at %.2f s (%.2f s long, %d cycles)',
      [E.Name, FTime, FCameraAnim.Duration, FCameraCycles])
  else
    WritelnLog('Doom3World', 'Cinematic camera %s at %.2f s', [E.Name, FTime]);
  if (FTime < FSkipUntil) and not FSkipping then
    { the cinematic goes on with this camera: skip it too }
    StartSkipping;
end;

procedure TD3Game.UpdateTeleportExit;
var
  E: TD3MapEntity;
  Yaw: Single;
begin
  if (FTeleportExit = nil) or (FTime < FTeleportExitTime) then
    Exit;
  E := FTeleportExit;
  FTeleportExit := nil;
  if FCameraEntity = FTeleportView then
    StopCamera;
  FTeleportView := nil;
  FTeleportPending := True;
  FTeleportPos := D3ToCge(E.Origin);
  FTeleportYaw := E.Angle;
  Yaw := DegToRad(E.Angle);
  FKnockVel := Vector3(Cos(Yaw), Sin(Yaw), 0) * E.FloatValue('push', 300);
  FKnockReplace := True;
  FKnockAir := False;
  WritelnLog('Doom3World', 'Teleport to %s (pushed %.0f units a second)', [E.Name, E.FloatValue('push', 300)]);
end;

procedure TD3Game.StopCamera;
var
  E: TD3MapEntity;
begin
  E := FCameraEntity;
  FCameraEntity := nil;
  FSkipRanOut := False;
  FCameraAnim := nil;
  { idCameraAnim::Stop activates its targets }
  if (E <> nil) and (E.Value('spawnclass') = 'idCameraAnim') then
  begin
    WritelnLog('Doom3World', 'Cinematic camera %s done at %.2f s', [E.Name, FTime]);
    ActivateTargets(E);
  end;
end;

{ The tic a camera started on a tic ends on, counted like Doom 3 BFG:
  its clock is whole milliseconds, floor(tic * 1000 / 60), and
  idCameraAnim::GetViewParms stops at the first tic whose
  (time - starttime) * frameRate / 1000, integers, reaches the last frame:
  half the time a tic after the exact end (le_enpro1's exit cameras ended
  a tic early here, its white fade 2 tics early). Env CD3_CAMERA_MS=0: the
  exact end's next tic. }
var
  CameraMs: Integer = -1;

function CameraEndTime(const Start, Duration: Single): Single;
var
  N: Int64;
  StartMs, NeedMs: Int64;
begin
  if CameraMs < 0 then
    CameraMs := Ord(GetEnvironmentVariable('CD3_CAMERA_MS') <> '0');
  N := Round(Start * 60);
  if (CameraMs = 0) or (Abs(N / 60 - Start) > 0.0005) then
    Exit(TicCeil(Start + Duration));
  StartMs := (N * 1000) div 60;
  NeedMs := StartMs + Ceil(Duration * 1000 - 0.01);
  N := (NeedMs * 60) div 1000;
  while (N * 1000) div 60 < NeedMs do
    Inc(N);
  Result := N / 60;
end;

procedure TD3Game.UpdateCamera;
var
  OldLate, EndTime: Single;
begin
  if FCameraAnim = nil then
    Exit;
  if FCameraCycles <= 1 then
    EndTime := CameraEndTime(FCameraStart, FCameraAnim.Duration)
  else
    EndTime := FCameraStart + FCameraAnim.Duration;
  if FTime < EndTime - 0.0005 then
    Exit;
  Dec(FCameraCycles);
  if FCameraCycles > 0 then
    FCameraStart := FCameraStart + FCameraAnim.Duration
  else
  begin
    FCameraChainTime := EndTime;
    OldLate := FEventLate;
    if EventLateOn then
      FEventLate := Min(0.5, Max(0, FTime - TicCeil(FCameraChainTime)));
    try
      StopCamera;
    finally
      FCameraChainTime := -1;
      FEventLate := OldLate;
    end;
  end;
end;

procedure TD3Game.SkipCinematic;
begin
  if (FCameraEntity <> nil) and not FSkipping then
    StartSkipping;
end;

procedure TD3Game.StartSkipping;
begin
  { gameLocal.SkipCinematic: the game runs on (its relays, fades and
    scripts keep their timing) until the cinematic is over, muted }
  FSkipping := True;
  FSkipRanOut := False;
  FSkipStart := FTime;
  FSkipTimer := Timer;
  FSkipMaxTime := FTime + 600;
  FSkipVolume := SoundEngine.Volume;
  SoundEngine.Volume := 0;
end;

procedure TD3Game.UpdateSkipping;
begin
  if not FSkipping or ((FCameraEntity <> nil) and (FTime < FSkipMaxTime)) then
    Exit;
  { the cameras a cinematic starts soon after (a chain of shots) are
    skipped too }
  FSkipping := False;
  FSkipRanOut := FCameraEntity <> nil;
  FSkipUntil := FTime + 1;
  SoundEngine.Volume := FSkipVolume;
  WritelnLog('Doom3World', 'Cinematic skipped: %.1f s of game time in %.1f s',
    [FTime - FSkipStart, TimerSeconds(Timer, FSkipTimer)]);
end;

function TD3Game.CinematicActive: Boolean;
begin
  Result := FCameraEntity <> nil;
end;

function TD3Game.PlayerHiddenFromAI: Boolean;
begin
  Result := NoTarget or (CinematicHidesPlayer and CinematicActive);
end;

procedure TD3Game.RemoveCinematicEnemies(const Camera: TD3MapEntity);
var
  Mon: TD3Monster;
  Gone: array of TD3MapEntity;
  E: TD3MapEntity;
  After: Boolean;
begin
  { idGameLocal::SetCamera: unless the camera has "ignore_enemies", the
    monsters that aren't needed for the cinematic ("cinematic"), aren't
    dormant and are after the player go }
  if (not CinematicHidesPlayer) or Camera.BoolValue('ignore_enemies') then
    Exit;
  Gone := nil;
  for Mon in FMonsters do
  begin
    if Mon.Removed or (Mon.State = msDead) or (Mon.Model = nil) or Mon.Model.Dormant or
       Mon.Model.Entity.BoolValue('cinematic') then
      Continue;
    if Mon.Actor <> nil then
      After := Mon.Actor.HasEnemy and Mon.Actor.Thinking
    else
      After := Mon.State in [msChase, msAttack];
    if After then
    begin
      SetLength(Gone, Length(Gone) + 1);
      Gone[High(Gone)] := Mon.Model.Entity;
    end;
  end;
  for E in Gone do
  begin
    WritelnLog('Doom3World', '%s removed for the cinematic %s (after the player)', [E.Name, Camera.Name]);
    RemoveEntity(E);
  end;
end;

function TD3Game.CinematicName: String;
begin
  if FCameraEntity <> nil then
    Result := FCameraEntity.Name
  else
    Result := '';
end;

procedure TD3Game.CinematicView(out Position, Direction, Up: TVector3; out FovDeg: Single);
var
  Origin, Fwd, U: TVector3;
  M: TMatrix3;
  Target: TD3MapEntity;
begin
  if FCameraAnim <> nil then
  begin
    FCameraAnim.Sample(FTime - FCameraStart, Origin, Fwd, U, FovDeg);
    Origin := Origin + FCameraOffset;
  end else
  if FCameraEntity <> nil then
  begin
    { idCameraView: from the entity, along its axis or at "cameraTarget" }
    Origin := FCameraEntity.Origin;
    M := FCameraEntity.Rotation;
    Fwd := Vector3(M.Data[0, 0], M.Data[0, 1], M.Data[0, 2]);
    U := Vector3(M.Data[2, 0], M.Data[2, 1], M.Data[2, 2]);
    Target := FindEntity(FCameraEntity.Value('cameraTarget'));
    if (Target <> nil) and (Target <> FCameraEntity) and
       not (Target.Origin - Origin).IsZero then
    begin
      Fwd := (Target.Origin - Origin).Normalize;
      U := Vector3(0, 0, 1);
    end;
    FovDeg := FCameraEntity.FloatValue('fov', 90);
  end else
  begin
    Origin := TVector3.Zero;
    Fwd := Vector3(1, 0, 0);
    U := Vector3(0, 0, 1);
    FovDeg := 90;
  end;
  Position := D3ToCge(Origin);
  Direction := D3ToCge(Fwd);
  Up := D3ToCge(U);
end;

procedure TD3Game.StartFade(const Target: TVector4; const Seconds: Single);
begin
  FFadeFrom := FadeColor;
  FFadeTo := Target;
  FFadeStart := FTime - FEventLate;
  FFadeTime := Max(0, Seconds);
  if not TVector4.PerfectlyEquals(FFadeFrom, FFadeTo) then
    WritelnLog('Doom3World', 'Fade to %s in %.2f s (at %.2f s)', [FFadeTo.ToString, FFadeTime, FFadeStart]);
end;

function TD3Game.FadeColor: TVector4;
var
  F: Single;
begin
  if FFadeTime <= 0 then
    Exit(FFadeTo);
  F := EnsureRange((FTime - FFadeStart) / FFadeTime, 0, 1);
  Result := FFadeFrom + (FFadeTo - FFadeFrom) * F;
end;

function TD3Game.TakeTeleport(out FeetPos: TVector3; out YawDeg: Single): Boolean;
begin
  Result := FTeleportPending;
  FeetPos := FTeleportPos;
  YawDeg := FTeleportYaw;
  FTeleportPending := False;
end;

procedure TD3Game.FadeLight(const Light: Integer; const Target, Seconds: Single);
var
  F: TD3LightFade;
  I: Integer;
begin
  for I := FLightFades.Count - 1 downto 0 do
    if FLightFades[I].Light = Light then
      FLightFades.Delete(I);
  if Seconds <= 0 then
  begin
    FMap.SetLightFade(Light, Target);
    Exit;
  end;
  F.Light := Light;
  F.From := FMap.Light(Light).Fade;
  F.Target := Target;
  F.Start := FTime;
  F.Duration := Seconds;
  FLightFades.Add(F);
end;

procedure TD3Game.UpdateLightFades;
var
  I: Integer;
  F: TD3LightFade;
  T: Single;
begin
  for I := FLightFades.Count - 1 downto 0 do
  begin
    F := FLightFades[I];
    T := EnsureRange((FTime - F.Start) / F.Duration, 0, 1);
    FMap.SetLightFade(F.Light, F.From + (F.Target - F.From) * T);
    if T >= 1 then
      FLightFades.Delete(I);
  end;
end;

function TD3Game.ScriptSoundSource(const Handle: Integer): TCastleSoundSource;
var
  E: TD3MapEntity;
  T: TCastleTransform;
begin
  if FSoundSources.TryGetValue(Handle, Result) then
    Exit;
  Result := nil;
  if Handle = WeaponHandle then
  begin
    { the weapon's sounds: at the player's eye (UpdateWeapon moves it) }
    T := TCastleTransform.Create(nil);
    T.Translation := FPlayerEye;
    FMap.Add(T);
    FSoundTransforms.Add(T);
    Result := TCastleSoundSource.Create(T);
    T.AddBehavior(Result);
    FSoundSources.Add(Handle, Result);
    Exit;
  end;
  E := HandleEntity(Handle);
  if E = nil then
    Exit;
  { the sound follows the entity's scene, or stays at its origin }
  T := NewSoundAnchor(TransformOf(E.Name), D3ToCge(E.Origin), E.Name);
  Result := TCastleSoundSource.Create(T);
  T.AddBehavior(Result);
  FSoundSources.Add(Handle, Result);
end;

function TD3Game.StartScriptSound(const Handle: Integer; const ShaderName: String;
  const Channel: Integer): Single;
var
  Snd: TCastleSound;
  Source: TCastleSoundSource;
  Playing: TCastlePlayingSoundSource;
begin
  Result := 0;
  Snd := SoundFromShader(ShaderName);
  if Snd = nil then
    Exit;
  Source := ScriptSoundSource(Handle);
  if Source = nil then
    Exit;
  { a new sound on a channel replaces the old one (channel 0: any) }
  if Channel <> 0 then
    StopScriptSound(Handle, Channel);
  Playing := TCastlePlayingSoundSource.Create(nil);
  Playing.Sound := Snd;
  { channel 0 sounds free themselves (set before playing) }
  Playing.FreeOnStop := Channel = 0;
  { voices (SND_CHANNEL_VOICE, VOICE2) keep their source when all are in
    use: other sounds (priority 0.5) don't cut a line off }
  if Channel in [1, 2] then
    Playing.Priority := 2;
  Source.Play(Playing);
  if Channel <> 0 then
    FScriptSounds.AddOrSetValue(IntToStr(Handle) + ':' + IntToStr(Channel), Playing);
  Result := Snd.Duration;
  if Source.Parent <> nil then
  begin
    NoteShakes(ShaderName, SoundSourceHome(Source), Snd.Duration);
    UpdateSoundAnchor(Source);
  end;
end;

procedure TD3Game.StopScriptSound(const Handle, Channel: Integer);
var
  Key: String;
  Playing: TCastlePlayingSoundSource;
begin
  Key := IntToStr(Handle) + ':' + IntToStr(Channel);
  if FScriptSounds.TryGetValue(Key, Playing) then
  begin
    Playing.Stop;
    FScriptSounds.Remove(Key);
  end;
end;

procedure TD3Game.ClearScriptSounds;
var
  Playing: TCastlePlayingSoundSource;
begin
  for Playing in FScriptSounds.Values do
    Playing.Stop;
  FScriptSounds.Clear;
  FSoundSources.Clear;
  FSoundTransforms.Clear;
end;

function TD3Game.ActorStatus: String;
var
  A: TD3Actor;
begin
  Result := '';
  for A in FActors do
  begin
    Result := Result + Format('%s: %s, legs %s (%s), torso %s (%s), at %s%s', [A.Model.Entity.Name, A.StateName,
      A.Channels[2].StateName, A.Channels[2].AnimName, A.Channels[1].StateName, A.Channels[1].AnimName,
      CgeToD3(A.Model.Holder.Translation).ToString,
      BoolToStr(A.Moving, ', moving', '')]);
    if A.HasEnemy then
      Result := Result + ', enemy player';
    if not A.LookAngles.IsZero then
      Result := Result + Format(', yaw %.0f, looks %.0f %.0f (focus %d for %.2f s)',
        [A.Yaw, A.LookAngles.X, A.LookAngles.Y, A.FocusTarget, A.FocusUntil - FTime]);
    if A.Main <> nil then
      Result := Result + ', in ' + A.Main.CallStack;
    Result := Result + LineEnding;
  end;
end;

function TD3Game.EntityCensus: TStringList;

  { the entity's key, else its def's: set and not 0 }
  function KeyOn(const E: TD3MapEntity; const Key: String): Boolean;
  var
    Def: TStringList;
    V: String;
  begin
    V := E.Value(Key);
    if V = '' then
    begin
      Def := Decls.EntityDef(E.ClassName_);
      if Def <> nil then
        V := Def.Values[Key];
    end;
    Result := (V <> '') and (StrToFloatDef(V, 1) <> 0);
  end;

  function Line(const E: TD3MapEntity; const Spawned: Boolean): String;
  var
    State, Extra: String;
    Item: TD3Item;
    Mon: TD3Monster;
    A: TD3Actor;
    Trig: TD3Trigger;
    Next: Single;
    I: Integer;
  begin
    Extra := '';
    if FRemovedNames.IndexOf(LowerCase(E.Name)) >= 0 then
      State := 'removed'
    else
    if TDoom3Map.EntityInhibited(E) then
      State := 'inhibited'
    else
    if TDoom3Map.EntitySpawnFunc(E) then
      State := 'spawnfunc'
    else
    { idGameLocal::SpawnEntityDef: no entityDef, no entity }
    if (Decls.EntityDef(E.ClassName_) = nil) and not Spawned then
      State := 'nodef'
    else
    if Spawned then
      State := 'spawned'
    else
      State := 'alive';
    { idTrigger_Multi removes itself after firing when "wait" is below 0
      (trigger_once): here it stays, disabled for good; one whose "delay"
      hasn't passed yet hasn't fired (TriggerAction removes it) }
    if State = 'alive' then
      for I := 0 to FPending.Count - 1 do
        if FPending[I].Entity = E then
          State := 'pending';
    if State = 'alive' then
      for Trig in FTriggers do
        if (Trig.Entity = E) and (Trig.Kind <> tkHurt) and Trig.Disabled and
           ((Trig.Kind = tkOnce) or (Trig.Wait < 0)) then
          State := 'removed';
    { a relay too (idTrigger_Multi): fired with "wait" below 0 }
    if (State = 'alive') and FRelayNext.TryGetValue(LowerCase(E.Name), Next) and (Next >= 1E29) then
      State := 'removed';
    if State = 'pending' then
      State := 'alive';
    if State = 'alive' then
      for Item in FItems do
        if (Item.Entity = E) and Item.PickedUp then
        begin
          { idItem::Pickup keeps the (hidden) entity of an item that is
            carried, an objective or respawns; the others go 5 s later }
          if KeyOn(E, 'inv_carry') or KeyOn(E, 'inv_objective') or KeyOn(E, 'no_respawn') or
             KeyOn(E, 'respawn') then
            State := 'carried'
          else
            State := 'picked';
        end;
    for Mon in FMonsters do
      if (Mon.Model <> nil) and (Mon.Model.Entity = E) then
      begin
        if Mon.Removed then
          State := 'removed'
        else
        if ((Mon.State = msDead) or (Mon.Health <= 0)) and (State <> 'removed') then
          State := 'dead';
        Extra := Format('health %d', [Mon.Health]);
      end;
    for A in FActors do
      if (A.Model <> nil) and (A.Model.Entity = E) then
        Extra := Trim(A.StateName + ' ' + Extra);
    Result := E.Name + #9 + E.ClassName_ + #9 + State + #9 + Extra;
  end;

var
  I: Integer;
  E: TD3MapEntity;
begin
  Result := TStringList.Create;
  { the first one is the worldspawn }
  for I := 1 to FMap.MapFile.Entities.Count - 1 do
  begin
    E := FMap.MapFile.Entities[I];
    if E.Name <> '' then
      Result.Add(Line(E, False));
  end;
  for E in FScriptSpawned do
    Result.Add(Line(E, True));
end;

function TD3Game.ScriptStatus: String;
var
  M: TD3ScriptMover;
  Moving, Turning: Integer;
begin
  if FScript = nil then
    Exit('No scripts');
  Moving := 0;
  Turning := 0;
  for M in FScriptMovers.Values do
  begin
    if M.Moving then
      Inc(Moving);
    if M.Rotating then
      Inc(Turning);
  end;
  Result := Format('%d script threads, %d script movers (%d moving, %d rotating), %d bound entities%s',
    [FScript.ThreadCount, FScriptMovers.Count, Moving, Turning, FBindings.Count,
     BoolToStr(ScriptsPaused, ', paused', '')]);
end;

procedure TD3Game.OpenTeam(const Door: TD3Mover);
var
  M: TD3Mover;
begin
  if Door.Locked then
    Exit;
  if Door.Team = '' then
    Door.Open
  else
    for M in FMovers do
      if (M.Kind = mkDoor) and (M.Team = Door.Team) then
        M.Open;
end;

procedure TD3Game.CloseTeam(const Door: TD3Mover);
var
  M: TD3Mover;
begin
  if Door.Team = '' then
    Door.Close
  else
    for M in FMovers do
      if (M.Kind = mkDoor) and (M.Team = Door.Team) then
        M.Close;
end;

procedure TD3Game.LockTeam(const Door: TD3Mover; const Value: Boolean);
var
  M: TD3Mover;
begin
  { idDoor::Lock: unlocking sounds (once a team), locking shuts it }
  if Door.Locked and not Value then
    PlaySoundAt(Door.Brush.Entity.Value('snd_unlocked'), Door.Brush.Scene.WorldBoundingBox.Center);
  if Door.Team = '' then
    Door.Locked := Value
  else
    for M in FMovers do
      if (M.Kind = mkDoor) and (M.Team = Door.Team) then
        M.Locked := Value;
  if Value then
    CloseTeam(Door);
end;

procedure TD3Game.ActivateKeyed(const E: TD3MapEntity; const Prefix: String);
var
  I: Integer;
  Target: TD3MapEntity;
begin
  for I := 0 to E.Pairs.Count - 1 do
    if SameText(Copy(E.Pairs.Names[I], 1, Length(Prefix)), Prefix) then
    begin
      Target := FindEntity(E.Pairs.ValueFromIndex[I]);
      if Target <> nil then
        Activate(Target);
    end;
end;

procedure TD3Game.ActivateDoor(const Door: TD3Mover);
var
  E: TD3MapEntity;
  Sync, M: TD3Mover;
  OnlyUnlock: Boolean;
begin
  E := Door.Brush.Entity;
  if Door.Locked then
  begin
    SetEntityParm(FindEntity(E.Value('buddy')), 7, 1);
    OnlyUnlock := Door.LockKind = 2;
    LockTeam(Door, False);
    WritelnLog('Doom3World', 'Door %s unlocked%s', [E.Name, Iff(OnlyUnlock, '', ' and opened')]);
    if OnlyUnlock then
      Exit;
  end;
  { not while the door it is synchronized with is open }
  Sync := DoorMover(E.Value('syncLock'));
  if (Sync <> nil) and (Sync.State <> dsClosed) then
    Exit;
  { (a func_plat only moves) }
  if SameText(E.ClassName_, 'func_door') then
  begin
    ActivateTargets(E);
    SetEntityParm(E, 7, 1);
  end;
  { idMover_Binary::Use_BinaryMover }
  if Door.Disabled then
    Exit;
  if Door.State in [dsClosed, dsClosing] then
    OpenTeam(Door)
  else
  if (Door.State = dsOpening) or Door.Toggle and (Door.Wait <> -1) then
    CloseTeam(Door)
  else
    { open: it waits again ("wait" -1: for ever) }
    for M in FMovers do
      if (M = Door) or (M.Kind = mkDoor) and (Door.Team <> '') and (M.Team = Door.Team) then
        M.Timer := 0;
end;

function TD3Game.TransformOf(const AName: String): TCastleTransform;
var
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  SL: TD3ScriptLight;
begin
  SL := ScriptLightOf(AName);
  if SL <> nil then
    Exit(SL.Light);
  B := FMap.FindBrush(AName);
  if B <> nil then
    Exit(B.Scene);
  ME := FMap.FindModelEntity(AName);
  if ME <> nil then
    Exit(ME.Holder);
  Result := nil;
end;

procedure TD3Game.PlayerCarried(const Delta: TVector3);
begin
  if FHasPrevEye then
    FPrevEye := FPrevEye + Delta;
end;

procedure TD3Game.SetPlayerRide(const T: TCastleTransform; const Local, Eye: TVector3);
begin
  FRideFrom := T;
  FRideLocal := Local;
  FRideEye := Eye;
end;

function TD3Game.IsRideTransform(const T: TCastleTransform): Boolean;
var
  SM: TD3ScriptMover;
  Mv: TD3Mover;
begin
  if T = nil then
    Exit(False);
  for SM in FScriptMovers.Values do
    if SM.Transform = T then
      Exit(True);
  for Mv in FMovers do
    if (Mv.Brush <> nil) and (Mv.Brush.Scene = T) then
      Exit(True);
  Result := FindBinding(T) <> nil;
end;

function TD3Game.RideCarries(const T: TCastleTransform; const Eye, Delta: TVector3): Boolean;
const
  MaxStep = 200;
  { below the feet that still counts as standing on it }
  Reach = 24;
var
  Hit: TRayCollision;
begin
  if Delta.Length <= MaxStep then
    Exit(True);
  Result := False;
  if (FMap = nil) or (FMap.World = nil) then
    Exit;
  Hit := FMap.World.WorldRay(Eye + Delta, Vector3(0, -1, 0));
  try
    Result := (Hit <> nil) and (Hit.Count > 0) and
      (Hit.Distance <= EyeHeight + Reach) and
      (RideTransform(Hit[0].Item) = T);
  finally FreeAndNil(Hit) end;
end;

function TD3Game.RideTransform(const Item: TCastleTransform): TCastleTransform;
begin
  Result := Item;
  while (Result <> nil) and (Result <> FMap) do
  begin
    if IsRideTransform(Result) then
      Exit;
    Result := Result.Parent;
  end;
  Result := nil;
end;

function TD3Game.FindBinding(const Child: TCastleTransform): TD3Binding;
begin
  for Result in FBindings do
    if Result.Child = Child then
      Exit;
  Result := nil;
end;

procedure TD3Game.Bind(const Child, Parent: TCastleTransform);
var
  Bnd: TD3Binding;
  P: TCastleTransform;
  Guard: Integer;
begin
  if (Child = nil) or (Parent = nil) or (Child = Parent) then
    Exit;
  { no loops: the parent must not be bound to the child }
  P := Parent;
  Guard := 0;
  while (P <> nil) and (Guard < 100) do
  begin
    if P = Child then
      Exit;
    Bnd := FindBinding(P);
    if Bnd = nil then
      Break;
    P := Bnd.Parent;
    Inc(Guard);
  end;
  Bnd := FindBinding(Child);
  if Bnd = nil then
  begin
    Bnd := TD3Binding.Create;
    Bnd.Child := Child;
    FBindings.Add(Bnd);
  end;
  Bnd.Parent := Parent;
  Bnd.JointModel := nil;
  Bnd.Joint := '';
  { both are children of the map (world space): child = parent * relative }
  Bnd.ChildInParent := Parent.InverseTransform * Child.Transform;
  FBindingsSorted := False;
end;

function TD3Game.BindingParentMatrix(const Bnd: TD3Binding): TMatrix4;
var
  J, World: TMatrix4;
  P: TVector3;
begin
  Result := Bnd.Parent.Transform;
  if (Bnd.JointModel = nil) or (Bnd.JointModel.Instance = nil) or
     not Bnd.JointModel.Instance.JointTransform(Bnd.Joint, J) then
    Exit;
  { the joint in the scene, the scene in its holder, the holder in the map }
  World := Bnd.JointModel.Holder.Transform * Bnd.JointModel.Instance.Scene.Transform * J;
  if Bnd.Oriented then
    Result := World
  else
  begin
    { the joint's position, the model's axis }
    P := World.MultPoint(TVector3.Zero);
    Result := Bnd.JointModel.Holder.Transform;
    Result.Columns[3] := Vector4(P, 1);
  end;
end;

function TD3Game.BindToJoint(const Child: TCastleTransform; const Model: TD3ModelEntity;
  const JointName: String; const Oriented: Boolean): Boolean;
var
  Bnd: TD3Binding;
  J, Inv: TMatrix4;
begin
  Result := (Child <> nil) and (Model <> nil) and (Model.Instance <> nil) and
    (Child <> Model.Holder) and Model.Instance.JointTransform(JointName, J);
  if not Result then
    Exit;
  Bind(Child, Model.Holder);
  Bnd := FindBinding(Child);
  if Bnd = nil then
    Exit(False);
  Bnd.JointModel := Model;
  Bnd.Joint := JointName;
  Bnd.Oriented := Oriented;
  if not BindingParentMatrix(Bnd).TryInverse(Inv) then
    Inv := TMatrix4.Identity;
  Bnd.ChildInParent := Inv * Child.Transform;
end;

procedure TD3Game.Unbind(const Child: TCastleTransform);
var
  Bnd: TD3Binding;
begin
  Bnd := FindBinding(Child);
  if Bnd <> nil then
    FBindings.Remove(Bnd);
  FBindingsSorted := False;
end;

procedure TD3Game.SpawnBindings;
var
  E: TD3MapEntity;
  N, BoundTriggers: Integer;
  Inv: TMatrix4;
  T: TD3Trigger;
begin
  if FMap.MapFile = nil then
    Exit;
  { trigger volumes ride with their masters (idTrigger bound to a mover:
    le_hell_post's teleporter traps come down onto the bridge) }
  BoundTriggers := 0;
  for T in FTriggers do
    if (T.Entity.Value('bind') <> '') and (TransformOf(T.Entity.Value('bind')) <> nil) and
       BindTrigger(T.Entity, TransformOf(T.Entity.Value('bind')), FMap.FindModelEntity(T.Entity.Value('bind')),
         T.Entity.Value('bindToJoint'), T.Entity.BoolValue('bindOrientated', True)) then
      Inc(BoundTriggers);
  if BoundTriggers > 0 then
    WritelnLog('Doom3World', 'Trigger volumes bound to movers: %d', [BoundTriggers]);
  { lights ride with their masters (FLightBindings); other entities that
    aren't brushes or models are not bound }
  for E in FMap.MapFile.Entities do
    if (E.Value('bind') <> '') and (TransformOf(E.Name) = nil) and (FMap.FindLight(E.Name) >= 0) and
       (TransformOf(E.Value('bind')) <> nil) then
    begin
      { a light riding with its master (idLight bound to a mover), at a
        joint of its model with "bindToJoint" }
      AddLightBinding(FMap.FindLight(E.Name), E.Value('bind'), E.Value('bindToJoint'),
        E.BoolValue('bindOrientated', True), TMatrix4.Identity, False);
    end else
    if (E.Value('bind') <> '') and (TransformOf(E.Name) = nil) then
    begin
      { an entity without a scene (phobos1's func_activator_1 rides the
        monorail through its door triggers) }
      if (TransformOf(E.Value('bind')) <> nil) and
         TransformOf(E.Value('bind')).Transform.TryInverse(Inv) then
      begin
        N := Length(FPointBindings);
        SetLength(FPointBindings, N + 1);
        FPointBindings[N].Entity := E;
        FPointBindings[N].Master := TransformOf(E.Value('bind'));
        FPointBindings[N].MasterStartInv := Inv;
      end;
    end else
    if E.Value('bind') <> '' then
    begin
      { "bindToJoint" with "bind": at that joint of the master's model
        ("bindOrientated", default 1) }
      if (E.Value('bindToJoint') = '') or
         not BindToJoint(TransformOf(E.Name), FMap.FindModelEntity(E.Value('bind')),
           E.Value('bindToJoint'), E.BoolValue('bindOrientated', True)) then
        Bind(TransformOf(E.Name), TransformOf(E.Value('bind')));
      { a light with a fixture model: the light goes with the model }
      if (FMap.FindLight(E.Name) >= 0) and (TransformOf(E.Value('bind')) <> nil) then
        AddLightBinding(FMap.FindLight(E.Name), E.Value('bind'), E.Value('bindToJoint'),
          E.BoolValue('bindOrientated', True), TMatrix4.Identity, False);
    end;
  if Length(FLightBindings) > 0 then
    WritelnLog('Doom3World', 'Lights bound to movers: %d', [Length(FLightBindings)]);
  if Length(FPointBindings) > 0 then
    WritelnLog('Doom3World', 'Entities without a scene bound to movers: %d', [Length(FPointBindings)]);
end;

function TD3Game.TriggerMasterMatrix(const T: TD3Trigger): TMatrix4;
var
  Model: TD3ModelEntity;
  J: TMatrix4;
begin
  Result := T.Master.Transform;
  Model := TD3ModelEntity(T.JointModel);
  if (Model = nil) or (Model.Instance = nil) or not Model.Instance.JointTransform(T.Joint, J) then
    Exit;
  J := Model.Holder.Transform * Model.Instance.Scene.Transform * J;
  if T.Oriented then
    Result := J
  else
    Result := TranslationMatrix(J.MultPoint(TVector3.Zero));
end;

function TD3Game.BindTrigger(const E: TD3MapEntity; const Master: TCastleTransform;
  const Model: TD3ModelEntity; const JointName: String; const Oriented: Boolean): Boolean;
var
  T: TD3Trigger;
  J: TMatrix4;
begin
  Result := False;
  for T in FTriggers do
    if T.Entity = E then
    begin
      T.Master := Master;
      T.JointModel := nil;
      T.Joint := '';
      T.Oriented := Oriented;
      if (Master <> nil) and (Model <> nil) and (Model.Holder = Master) and (Model.Instance <> nil) and
         (JointName <> '') and Model.Instance.JointTransform(JointName, J) then
      begin
        T.JointModel := Model;
        T.Joint := JointName;
      end;
      if Master <> nil then
      begin
        T.BoxBase := T.Box;
        T.PartsBase := Copy(T.Parts);
        T.Placed := False;
        T.MasterStart := TriggerMasterMatrix(T);
        T.LastMaster := T.MasterStart;
      end;
      Result := True;
    end;
end;

procedure TD3Game.AddLightBinding(const Light: Integer; const MasterName, JointName: String;
  const Oriented: Boolean; const MasterStart: TMatrix4; const UseMasterStart: Boolean);
var
  I, N: Integer;
  J: TMatrix4;
  Model: TD3ModelEntity;
begin
  if (Light < 0) or (TransformOf(MasterName) = nil) then
    Exit;
  Model := nil;
  if JointName <> '' then
  begin
    Model := FMap.FindModelEntity(MasterName);
    if (Model = nil) or (Model.Instance = nil) or not Model.Instance.JointTransform(JointName, J) then
      Exit;
  end;
  { bound again: the old binding goes }
  N := -1;
  for I := 0 to High(FLightBindings) do
    if FLightBindings[I].Light = Light then
      N := I;
  if N < 0 then
  begin
    N := Length(FLightBindings);
    SetLength(FLightBindings, N + 1);
  end;
  FLightBindings[N].Light := Light;
  FLightBindings[N].Master := TransformOf(MasterName);
  FLightBindings[N].MasterName := MasterName;
  FLightBindings[N].JointModel := Model;
  FLightBindings[N].Joint := JointName;
  FLightBindings[N].Oriented := Oriented;
  if UseMasterStart then
    FLightBindings[N].MasterStart := MasterStart
  else
    FLightBindings[N].MasterStart := LightMasterMatrix(N);
  { the light where the map puts it: the next update places it }
  FLightBindings[N].Matrix0 := FMap.Light(Light).Matrix;
  FLightBindings[N].Location0 := FMap.Light(Light).Location;
  FLightBindings[N].LastMaster := FLightBindings[N].MasterStart;
  if UseMasterStart then
    FLightBindings[N].LastMaster.Data[3, 3] := 2;
end;

function TD3Game.LightMasterMatrix(const I: Integer): TMatrix4;
var
  Model: TD3ModelEntity;
  J: TMatrix4;
begin
  Result := FLightBindings[I].Master.Transform;
  Model := FLightBindings[I].JointModel;
  if (Model = nil) or (Model.Instance = nil) or not Model.Instance.JointTransform(FLightBindings[I].Joint, J) then
    Exit;
  J := Model.Holder.Transform * Model.Instance.Scene.Transform * J;
  if FLightBindings[I].Oriented then
    Result := J
  else
    Result := TranslationMatrix(J.MultPoint(TVector3.Zero));
end;

function TD3Game.ClawIndex(const Model: TD3ModelEntity): Integer;
var
  I, K: Integer;
  AFName: String;
  Def: TStringList;
  AF: TD3ArticulatedFigure;
  C: TD3AFConstraint;
  Defined: Boolean;
begin
  for I := 0 to High(FClaws) do
    if FClaws[I].Model = Model then
      Exit(I);
  Result := -1;
  if (Model = nil) or (Model.Instance = nil) then
    Exit;
  AFName := Model.Entity.Value('articulatedFigure');
  if AFName = '' then
  begin
    Def := Decls.EntityDef(Model.Entity.ClassName_);
    if (Def = nil) or (Def.Values['spawnclass'] <> 'idAFEntity_ClawFourFingers') then
      Exit;
    AFName := Def.Values['articulatedFigure'];
  end;
  AF := ArticulatedFigure(AFName);
  if AF = nil then
    Exit;
  Result := Length(FClaws);
  SetLength(FClaws, Result + 1);
  FClaws[Result].Model := Model;
  FClaws[Result].Angle := 0;
  FClaws[Result].Target := 0;
  { idAFEntity_ClawFourFingers' clawConstraintNames: hinges claw1..claw4,
    turning their anchor joint about their axis }
  for K := 0 to 3 do
  begin
    FClaws[Result].Joints[K] := -1;
    FClaws[Result].Axes[K] := Vector3(1, 0, 0);
    for C in AF.Constraints do
      if SameText(C.Name, 'claw' + IntToStr(K + 1)) and (C.Kind = acHinge) and C.HasAnchor and
         (C.Anchor.Kind = avJoint) then
      begin
        FClaws[Result].Joints[K] := Model.Instance.Model.JointIndex(C.Anchor.Joint1);
        if C.HasAxis then
          FClaws[Result].Axes[K] := C.Axis.Evaluate(Model.Instance.Model.Joints, Defined).Normalize;
      end;
  end;
  WritelnLog('Doom3World', 'Claw %s: fingers on joints %d %d %d %d (%s)', [Model.Entity.Name,
    FClaws[Result].Joints[0], FClaws[Result].Joints[1], FClaws[Result].Joints[2], FClaws[Result].Joints[3], AFName]);
end;

procedure TD3Game.SetClawFingers(const Claw: Integer; const Angle: Single);
var
  K: Integer;
begin
  FClaws[Claw].Angle := Angle;
  for K := 0 to 3 do
    if FClaws[Claw].Joints[K] >= 0 then
      FClaws[Claw].Model.Instance.SetJointMod(FClaws[Claw].Joints[K],
        { the hinge's angle grows against the axis here: -60 spreads the
          fingers (the crane script's open claw), 20 closes them }
        QuatFromAxisAngle(FClaws[Claw].Axes[K], -DegToRad(Angle)));
end;

procedure TD3Game.UpdateClaws(const SecondsPassed: Single);
var
  I: Integer;
  Step: Single;
begin
  for I := 0 to High(FClaws) do
    if FClaws[I].Angle <> FClaws[I].Target then
    begin
      { idAFConstraint_HingeSteering: at most 0.5 degrees a tic (60 a
        second) }
      Step := 30 * SecondsPassed;
      if Abs(FClaws[I].Target - FClaws[I].Angle) <= Step then
        SetClawFingers(I, FClaws[I].Target)
      else
      if FClaws[I].Target > FClaws[I].Angle then
        SetClawFingers(I, FClaws[I].Angle + Step)
      else
        SetClawFingers(I, FClaws[I].Angle - Step);
    end;
end;

procedure TD3Game.UpdateLightBindings;
var
  T: TD3Trigger;
  I: Integer;
  M, Delta, Inv, InvDelta: TMatrix4;
begin
  for I := 0 to High(FLightBindings) do
  begin
    M := LightMasterMatrix(I);
    if TMatrix4.Equals(M, FLightBindings[I].LastMaster, 0.0001) then
      Continue;
    FLightBindings[I].LastMaster := M;
    { the master's movement since the bind, applied to the light }
    if not FLightBindings[I].MasterStart.TryInverse(Inv) then
      Continue;
    Delta := M * Inv;
    if not Delta.TryInverse(InvDelta) then
      Continue;
    FMap.SetLightPose(FLightBindings[I].Light, Delta.MultPoint(FLightBindings[I].Location0),
      FLightBindings[I].Matrix0 * InvDelta);
  end;
  { the trigger volumes: the box of the moved volume }
  for T in FTriggers do
    if T.Master <> nil then
    begin
      M := TriggerMasterMatrix(T);
      if TMatrix4.Equals(M, T.LastMaster, 0.0001) then
        Continue;
      T.LastMaster := M;
      if T.MasterStart.TryInverse(Inv) then
      begin
        T.Box := T.BoxBase.Transform(M * Inv);
        T.TransformParts(M * Inv, True);
        T.Placement := M * Inv;
        T.Placed := T.Placement.TryInverse(T.PlacementInv);
      end;
    end;
end;

{ Entities others are bound to that have no model (erebus3's and
  erebus4's death orbs: blade -> func_shaking -> its spinning origin -> the
  orb) get an empty scene to carry their place, so the chain follows its
  master and the shaker shakes what is bound to it; before, the blades
  were bound to nothing and stayed where the map put them. }
procedure TD3Game.SpawnBindAnchors;
var
  E, Master: TD3MapEntity;
  Masters: TStringList;
  Count: Integer;
  First: String;
begin
  if FMap.MapFile = nil then
    Exit;
  Masters := TStringList.Create;
  try
    Masters.Sorted := True;
    Masters.Duplicates := dupIgnore;
    Masters.CaseSensitive := False;
    for E in FMap.MapFile.Entities do
      if E.Value('bind') <> '' then
        Masters.Add(E.Value('bind'));
    Count := 0;
    First := '';
    for E in FMap.MapFile.Entities do
    begin
      if (E.Name = '') or (Masters.IndexOf(E.Name) < 0) or (TransformOf(E.Name) <> nil) then
        Continue;
      Master := E;
      { lights, trigger volumes and the world carry nothing; an entity
        with a model that wasn't built (a model entity's) stays as it is }
      if SameText(Master.ClassName_, 'worldspawn') or SameText(Master.ClassName_, 'light') or
         (FMap.FindLight(Master.Name) >= 0) or (Master.Value('model') <> '') or
         (Copy(LowerCase(Master.ClassName_), 1, 8) = 'trigger_') then
        Continue;
      FMap.SpawnBrushEntity(Master);
      Inc(Count);
      if First = '' then
        First := Master.Name + ' (' + Master.ClassName_ + ')';
    end;
    if Count > 0 then
      WritelnLog('Doom3World', 'Bind anchors: %d entities without a model carry what is bound to them (first: %s)',
        [Count, First]);
  finally
    Masters.Free;
  end;
end;

var
  BoundSpinKnown: Boolean = False;
  BoundSpinValue: Boolean;

function BoundSpin: Boolean;
begin
  if not BoundSpinKnown then
  begin
    BoundSpinKnown := True;
    BoundSpinValue := GetEnvironmentVariable('CD3_BOUND_SPIN') <> '0';
  end;
  Result := BoundSpinValue;
end;

procedure TD3Game.UpdateBindings;
var
  Bnd, P: TD3Binding;
  Mv: TD3Mover;
  I, K: Integer;
  M: TMatrix4;
  T, Scale: TVector3;
  R: TVector4;
begin
  { parents before their children, so chains (a crane's arm on its
    carrier) follow in the same frame }
  if not FBindingsSorted then
  begin
    for Bnd in FBindings do
    begin
      Bnd.Depth := 0;
      P := FindBinding(Bnd.Parent);
      while (P <> nil) and (Bnd.Depth < 100) do
      begin
        Inc(Bnd.Depth);
        P := FindBinding(P.Parent);
      end;
    end;
    { an insertion sort by depth (stable; a TComparer's function takes
      constref arguments in FPC 3.2.2 and const ones in newer FPCs) }
    for I := 1 to FBindings.Count - 1 do
    begin
      K := I;
      while (K > 0) and (FBindings[K - 1].Depth > FBindings[K].Depth) do
      begin
        FBindings.Exchange(K - 1, K);
        Dec(K);
      end;
    end;
    { a bound func_rotating spins in its master's frame (Doom 3's
      idRotating: erebus4's klaxon bulb on its tilted origin swept its
      spotlight's cone; the binding set its rotation every frame and the
      spin was lost). Env CD3_BOUND_SPIN=0 off. }
    for Bnd in FBindings do
    begin
      Bnd.SpinMover := nil;
      if BoundSpin then
        for Mv in FMovers do
          if (Mv.Kind = mkRotating) and (Mv.Brush <> nil) and (Mv.Brush.Scene = Bnd.Child) then
          begin
            Bnd.SpinMover := Mv;
            Break;
          end;
    end;
    FBindingsSorted := True;
  end;
  for Bnd in FBindings do
  begin
    M := BindingParentMatrix(Bnd) * Bnd.ChildInParent;
    if Bnd.SpinMover <> nil then
      M := M * RotationMatrixRad(DegToRad(Bnd.SpinMover.Angle), Bnd.SpinMover.RotAxis);
    { most parents don't move: don't touch their children's scenes }
    if TMatrix4.Equals(M, Bnd.Child.Transform, 0.01) then
      Continue;
    MatrixDecompose(M, T, R, Scale);
    Bnd.Child.Translation := T;
    Bnd.Child.Rotation := R;
  end;
end;

{ Scripts -------------------------------------------------------------------- }

{ CGE transformation of a Doom 3 origin and idMat3 (rows = axes). }
function D3PlacementMatrix(const Origin: TVector3; const M: TMatrix3): TMatrix4;
var
  C: Integer;
  U, W, Col: TVector3;
begin
  Result := TMatrix4.Identity;
  for C := 0 to 2 do
  begin
    U := CgeToD3(TVector3.One[C]);
    W := Vector3(
      U.X * M.Data[0, 0] + U.Y * M.Data[1, 0] + U.Z * M.Data[2, 0],
      U.X * M.Data[0, 1] + U.Y * M.Data[1, 1] + U.Z * M.Data[2, 1],
      U.X * M.Data[0, 2] + U.Y * M.Data[1, 2] + U.Z * M.Data[2, 2]);
    Col := D3ToCge(W);
    Result.Data[C, 0] := Col.X;
    Result.Data[C, 1] := Col.Y;
    Result.Data[C, 2] := Col.Z;
  end;
  Col := D3ToCge(Origin);
  Result.Data[3, 0] := Col.X;
  Result.Data[3, 1] := Col.Y;
  Result.Data[3, 2] := Col.Z;
end;

{ The Doom 3 origin and angles of a CGE transformation. }
procedure D3PlacementFromMatrix(const T: TMatrix4; out Origin, Angles: TVector3);
var
  M: TMatrix3;
  I: Integer;
  Axis, V: TVector3;
begin
  Origin := CgeToD3(Vector3(T.Data[3, 0], T.Data[3, 1], T.Data[3, 2]));
  for I := 0 to 2 do
  begin
    { the image of Doom 3 local axis I }
    Axis := D3ToCge(TVector3.One[I]);
    V := Vector3(
      T.Data[0, 0] * Axis.X + T.Data[1, 0] * Axis.Y + T.Data[2, 0] * Axis.Z,
      T.Data[0, 1] * Axis.X + T.Data[1, 1] * Axis.Y + T.Data[2, 1] * Axis.Z,
      T.Data[0, 2] * Axis.X + T.Data[1, 2] * Axis.Y + T.Data[2, 2] * Axis.Z);
    V := CgeToD3(V);
    M.Data[I, 0] := V.X;
    M.Data[I, 1] := V.Y;
    M.Data[I, 2] := V.Z;
  end;
  Angles := MatrixAngles(M);
end;

{ A point of a clamped uniform B-spline (degree 3, less with fewer points)
  at T in 0..1, like idCurve_NURBS with equal weights. }
function SplinePoint(const P: array of TVector3; const T: Single): TVector3;
var
  N, Degree, K, I, J, R: Integer;
  Knots: array of Single;
  D: array of TVector3;
  U, A: Single;
begin
  N := Length(P);
  if N = 0 then
    Exit(TVector3.Zero);
  if N = 1 then
    Exit(P[0]);
  Degree := Min(3, N - 1);
  { clamped knots: Degree + 1 zeros, uniform inside, Degree + 1 ones }
  SetLength(Knots, N + Degree + 1);
  for I := 0 to High(Knots) do
    if I <= Degree then
      Knots[I] := 0
    else
    if I >= N then
      Knots[I] := 1
    else
      Knots[I] := (I - Degree) / (N - Degree);
  U := EnsureRange(T, 0, 1);
  { the knot span holding U }
  K := Degree;
  while (K < N - 1) and (U >= Knots[K + 1]) do
    Inc(K);
  { de Boor }
  SetLength(D, Degree + 1);
  for J := 0 to Degree do
    D[J] := P[J + K - Degree];
  for R := 1 to Degree do
    for J := Degree downto R do
    begin
      I := J + K - Degree;
      if Knots[I + Degree - R + 1] - Knots[I] <= 0 then
        A := 0
      else
        A := (U - Knots[I]) / (Knots[I + Degree - R + 1] - Knots[I]);
      D[J] := D[J - 1] * (1 - A) + D[J] * A;
    end;
  Result := D[Degree];
end;

const
  SplineSteps = 512;

{ The parameter where the curve has gone Fraction of its length (Lengths:
  the length at SplineSteps + 1 even parameter steps). }
function SplineParamForLength(const Lengths: array of Single; const Fraction: Single): Single;
var
  Target, A: Single;
  Lo, Hi, Mid: Integer;
begin
  if Length(Lengths) < 2 then
    Exit(Fraction);
  Target := EnsureRange(Fraction, 0, 1) * Lengths[High(Lengths)];
  Lo := 0;
  Hi := High(Lengths);
  while Hi - Lo > 1 do
  begin
    Mid := (Lo + Hi) div 2;
    if Lengths[Mid] < Target then
      Lo := Mid
    else
      Hi := Mid;
  end;
  if Lengths[Hi] - Lengths[Lo] <= 0 then
    A := 0
  else
    A := (Target - Lengths[Lo]) / (Lengths[Hi] - Lengths[Lo]);
  Result := (Lo + A) / High(Lengths);
end;

{ Yaw (degrees) of the curve's direction at T. }
function SplineYaw(const P: array of TVector3; const T: Single): Single;
var
  D: TVector3;
begin
  D := SplinePoint(P, Min(1, T + 0.01)) - SplinePoint(P, Max(0, T - 0.01));
  if Sqr(D.X) + Sqr(D.Y) < 1e-6 then
    Exit(0);
  Result := RadToDeg(ArcTan2(D.Y, D.X));
end;

{ The control points of a curve key: "N ( x y z x y z ... )". }
function ParseCurve(const S: String): specialize TArray<TVector3>;
var
  Parts: TStringArray;
  N, I: Integer;
begin
  Result := nil;
  Parts := StringReplace(StringReplace(S, '(', ' ', [rfReplaceAll]), ')', ' ', [rfReplaceAll]).
    Split([' ', #9], TStringSplitOptions.ExcludeEmpty);
  if Length(Parts) < 1 then
    Exit;
  N := StrToIntDef(Parts[0], 0);
  N := Min(N, (Length(Parts) - 1) div 3);
  SetLength(Result, N);
  for I := 0 to N - 1 do
    Result[I] := Vector3(StrToFloatDef(Parts[1 + I * 3], 0, DefaultFormatSettings),
      StrToFloatDef(Parts[2 + I * 3], 0, DefaultFormatSettings),
      StrToFloatDef(Parts[3 + I * 3], 0, DefaultFormatSettings));
end;

{ Fraction of a move done after T of Total seconds, accelerating for
  Accel and decelerating for Decel seconds (idExtrapolate's
  EXTRAPOLATION_ACCELLINEAR / DECELLINEAR, a trapezoid of speed). }
function MoveFraction(const T, Total, Accel, Decel: Single): Single;
var
  A, D, V: Single;
begin
  if (Total <= 0) or (T >= Total) then
    Exit(1);
  if T <= 0 then
    Exit(0);
  A := Max(0, Accel);
  D := Max(0, Decel);
  if A + D > Total then
  begin
    A := Total * A / (A + D);
    D := Total - A;
  end;
  { top speed so that the whole move covers 1 }
  V := 1 / (Total - A / 2 - D / 2);
  if T < A then
    Result := 0.5 * V * Sqr(T) / A
  else
  if T <= Total - D then
    Result := 0.5 * V * A + V * (T - A)
  else
    Result := 1 - 0.5 * V * Sqr(Total - T) / D;
  Result := EnsureRange(Result, 0, 1);
end;

function TD3ScriptMover.Busy: Boolean;
begin
  Result := Moving or (Rotating and not RotContinuous);
end;

function TD3Game.HandleEntity(const Handle: Integer): TD3MapEntity;
begin
  if (FMap.MapFile = nil) or (Handle < 1) or (Handle > FMap.MapFile.Entities.Count) then
    Exit(nil);
  Result := FMap.MapFile.Entities[Handle - 1];
end;

function TD3Game.EntityHandle(const E: TD3MapEntity): Integer;
begin
  if (E = nil) or not FHandles.TryGetValue(LowerCase(E.Name), Result) then
    Result := 0;
end;

function TD3Game.ScriptFindEntity(const AName: String): Integer;
begin
  if SameText(AName, 'player1') then
    Exit(PlayerHandle);
  if not FHandles.TryGetValue(LowerCase(AName), Result) then
    Result := 0;
end;

function TD3Game.ScriptEntityName(const Handle: Integer): String;
var
  E: TD3MapEntity;
begin
  E := HandleEntity(Handle);
  if E <> nil then
    Result := E.Name
  else
    Result := '';
end;

function TD3Game.ScriptSwitchState(const T: TD3ScriptThread): Boolean;
var
  A: TD3Actor;
begin
  { idActor::UpdateScript: a setState switches in the same frame, so an
    actor's init reaches its state function before a later entity's script
    looks at it (cpu's archvile marks its minions a frame after the start:
    they must be waiting in monster_begin by then, or they teleport in) }
  A := FStateSwitch;
  FStateSwitch := nil;
  Result := (A <> nil) and (FActors.IndexOf(A) >= 0) and (A.Main = T) and A.HasIdeal and
    (GetEnvironmentVariable('CD3_SAME_FRAME_STATES') <> '0');
  if not Result then
    Exit;
  A.HasIdeal := False;
  A.StateName := A.IdealName;
  FScript.RestartThread(A.Main, A.IdealFunction, A.Handle);
  Result := A.Main.State = tsRunning;
end;

function TD3Game.ScriptEntityBusy(const Handle: Integer): Boolean;
var
  Actor: TD3Actor;
  M: TD3ScriptMover;
  Door: TD3Mover;
  E: TD3MapEntity;
begin
  if FScriptMovers.TryGetValue(Handle, M) and ScriptMoverBusy(M) then
    Exit(True);
  Actor := FindActor(Handle);
  if (Actor <> nil) and (Actor.WaitAction <> '') then
    Exit(True);
  E := HandleEntity(Handle);
  if E <> nil then
    for Door in FMovers do
      if (Door.Brush.Entity = E) and (Door.Kind = mkDoor) and
         (Door.State in [dsOpening, dsClosing]) then
        Exit(True);
  Result := False;
end;

function TD3Game.ScriptMover(const Handle: Integer): TD3ScriptMover;
var
  E: TD3MapEntity;
  T: TCastleTransform;
  Bnd: TD3Binding;
  Local: TMatrix4;
begin
  if FScriptMovers.TryGetValue(Handle, Result) then
    Exit;
  Result := nil;
  E := HandleEntity(Handle);
  if E = nil then
    Exit;
  T := TransformOf(E.Name);
  if T = nil then
    Exit;
  Result := TD3ScriptMover.Create;
  Result.Handle := Handle;
  Result.Transform := T;
  Bnd := FindBinding(T);
  if Bnd <> nil then
    Local := Bnd.ChildInParent
  else
    Local := T.Transform;
  D3PlacementFromMatrix(Local, Result.Origin, Result.Angles);
  Result.SpawnOrigin := Result.Origin;
  Result.SpawnAngles := Result.Angles;
  { idMover spawn args: "move_time" (default 1), "move_speed", "accel_time",
    "decel_time" }
  Result.MoveTime := E.FloatValue('move_time', 1);
  Result.MoveSpeed := E.FloatValue('move_speed', 0);
  Result.AccelTime := E.FloatValue('accel_time', 0);
  Result.DecelTime := E.FloatValue('decel_time', 0);
  FScriptMovers.Add(Handle, Result);
end;

procedure TD3Game.ApplyScriptMover(const M: TD3ScriptMover);
var
  Local: TMatrix4;
  Bnd: TD3Binding;
  T, Scale: TVector3;
  R: TVector4;
begin
  Local := D3PlacementMatrix(M.Origin, AnglesMatrix(M.Angles));
  Bnd := FindBinding(M.Transform);
  if Bnd <> nil then
  begin
    { UpdateBindings places it }
    Bnd.ChildInParent := Local;
    Exit;
  end;
  MatrixDecompose(Local, T, R, Scale);
  M.Transform.Translation := T;
  M.Transform.Rotation := R;
end;

procedure TD3Game.UpdateScriptMovers;
var
  M: TD3ScriptMover;
  F: Single;
  Changed: Boolean;
begin
  for M in FScriptMovers.Values do
  begin
    Changed := False;
    if M.Moving then
    begin
      F := MoveFraction(FTime - M.MoveStart, M.MoveDuration, M.AccelTime, M.DecelTime);
      if Length(M.Spline) > 0 then
      begin
        { along the curve, turning with it from the angles it had; the
          fraction is of the curve's length (env CD3_SPLINE_ARC=0: of its
          parameter) }
        if Length(M.SplineLengths) > 1 then
          F := Min(1, SplineParamForLength(M.SplineLengths, F)) + Ord(F >= 1);
        M.Origin := SplinePoint(M.Spline, Min(F, 1));
        M.Angles.Y := M.SplineAngleYaw0 + SplineYaw(M.Spline, Min(F, 1)) - M.SplineYaw0;
      end else
        M.Origin := M.MoveFrom + (M.MoveTo - M.MoveFrom) * F;
      if F >= 1 then
      begin
        M.Moving := False;
        M.Spline := nil;
      end;
      Changed := True;
    end;
    if M.Swaying and (M.SwayQuarter > 0) then
    begin
      M.Angles := M.SwayBase + M.SwayAmplitude * Sin((FTime - M.SwayStart) / M.SwayQuarter * Pi / 2);
      Changed := True;
    end;
    if M.Bobbing and (M.BobQuarter > 0) then
    begin
      M.Origin := M.BobBase + M.BobAmplitude * Sin((FTime - M.BobStart) / M.BobQuarter * Pi / 2);
      Changed := True;
    end;
    if M.Rotating then
    begin
      if M.RotContinuous then
        M.Angles := M.RotFrom + M.RotSpeed * (FTime - M.RotStart)
      else
      begin
        F := MoveFraction(FTime - M.RotStart, M.RotDuration, M.AccelTime, M.DecelTime);
        M.Angles := M.RotFrom + (M.RotTo - M.RotFrom) * F;
        if F >= 1 then
          M.Rotating := False;
      end;
      Changed := True;
    end;
    if Changed then
      ApplyScriptMover(M);
  end;
end;

procedure TD3Game.StartScripts;
var
  MainScript: String;
  Base, Key: String;
  Start: QWord;
  I: Integer;
  E: TD3MapEntity;
  F: TD3ScriptFunction;
begin
  FHandles.Clear;
  if FMap.MapFile = nil then
    Exit;
  for I := 0 to FMap.MapFile.Entities.Count - 1 do
    if FMap.MapFile.Entities[I].Name <> '' then
      FHandles.AddOrSetValue(LowerCase(FMap.MapFile.Entities[I].Name), I + 1);
  { like idGameLocal: the game's scripts, then the map's own }
  Base := TDoom3Map.MapBasePath(FMap.MapName);
  MainScript := 'script/doom_main.script';
  if not D3Fs.FileExists(MainScript) and not D3Fs.FileExists(Base + '.script') then
    Exit;
  Start := GetTickCount64;
  FScript := TD3ScriptVM.Create;
  FScript.Host := FScriptHost;
  try
    if D3Fs.FileExists(MainScript) then
      FScript.CompileFile(MainScript);
    { Resurrection of Evil: d3xp_main.script (its weapons, monsters and
      maps) on top of the base program, d3xp's own versions of shared
      files replacing the base ones through the file system }
    if D3Fs.FileExists('script/d3xp_main.script') then
      FScript.CompileFile('script/d3xp_main.script');
    if D3Fs.FileExists(Base + '.script') then
      FScript.CompileFile(Base + '.script');
  except
    on Ex: ED3ScriptError do
    begin
      WritelnWarning('Doom3World', 'Script error, scripts are off: %s', [Ex.Message]);
      FreeAndNil(FScript);
      Exit;
    end;
  end;
  WritelnLog('Doom3World', 'Scripts: %d functions from %d files compiled in %.2f s',
    [FScript.FunctionCount, FScript.FileCount, (GetTickCount64 - Start) / 1000]);
  { idWorldspawn: the map script's main, then worldspawn's "call" keys,
    all on the first frame }
  F := FScript.FindFunction('main');
  if F <> nil then
    FScript.QueueThread(F);
  E := FMap.MapFile.Entities[0];
  for I := 0 to E.Pairs.Count - 1 do
  begin
    Key := LowerCase(E.Pairs.Names[I]);
    if Copy(Key, 1, 4) = 'call' then
      CallScript(E.Pairs.ValueFromIndex[I], E.Name);
  end;
end;

procedure TD3Game.CallScript(const FunctionName: String; const Who: String);
var
  F: TD3ScriptFunction;
begin
  if FScript = nil then
  begin
    Unsupported('script function calls without scripts ("call" of ' + Who + ')');
    Exit;
  end;
  F := FScript.FindFunction(FunctionName);
  if F = nil then
  begin
    WritelnWarning('Doom3World', 'Script function "%s" (called by %s) not found', [FunctionName, Who]);
    Exit;
  end;
  FScript.QueueThread(F);
end;

{ idMover::VectorForDir }
function MoveDirVector(const Dir: Single; const Angles: TVector3): TVector3;
var
  Axis: TMatrix3;
  D: Integer;
begin
  D := Round(Dir);
  Axis := AnglesMatrix(Angles);
  case D of
    -1: Result := Vector3(0, 0, 1);   // UP
    -2: Result := Vector3(0, 0, -1);  // DOWN
    -3: Result := Vector3(Axis.Data[1, 0], Axis.Data[1, 1], Axis.Data[1, 2]);   // LEFT
    -4: Result := -Vector3(Axis.Data[1, 0], Axis.Data[1, 1], Axis.Data[1, 2]);  // RIGHT
    -5: Result := Vector3(Axis.Data[0, 0], Axis.Data[0, 1], Axis.Data[0, 2]);   // FORWARD
    -6: Result := -Vector3(Axis.Data[0, 0], Axis.Data[0, 1], Axis.Data[0, 2]);  // BACK
    -7: Result := Vector3(Axis.Data[2, 0], Axis.Data[2, 1], Axis.Data[2, 2]);   // REL_UP
    -8: Result := -Vector3(Axis.Data[2, 0], Axis.Data[2, 1], Axis.Data[2, 2]);  // REL_DOWN
    -9: Result := Vector3(Axis.Data[1, 0], Axis.Data[1, 1], Axis.Data[1, 2]);   // REL_LEFT
    -10: Result := -Vector3(Axis.Data[1, 0], Axis.Data[1, 1], Axis.Data[1, 2]); // REL_RIGHT
    -11: Result := Vector3(Axis.Data[0, 0], Axis.Data[0, 1], Axis.Data[0, 2]);  // REL_FORWARD
    -12: Result := -Vector3(Axis.Data[0, 0], Axis.Data[0, 1], Axis.Data[0, 2]); // REL_BACK
    else
      Result := Vector3(Cos(DegToRad(Dir)), Sin(DegToRad(Dir)), 0);
  end;
end;

function TD3Game.ScriptEvent(const Thread: TD3ScriptThread; const Target: Integer; const Event: TD3ScriptEvent;
  const Args: TD3ValueArray; var EventResult: TD3Value): Boolean;
var
  N, Key: String;
  E, Other: TD3MapEntity;
  M: TD3ScriptMover;
  Light, I, Count: Integer;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  Door: TD3Mover;
  Dist: Single;
  Def: TStringList;
  Trig: TD3Trigger;
  P: TD3EntityParms;

  function ArgF(const Index: Integer): Single;
  begin
    Result := D3ValueToFloat(Args[Index]);
  end;

  procedure StartMove(const Dest: TVector3);
  begin
    M.MoveFrom := M.Origin;
    M.MoveTo := Dest;
    M.MoveStart := FScriptNow;
    Dist := (Dest - M.Origin).Length;
    if M.MoveSpeed > 0 then
      M.MoveDuration := Dist / M.MoveSpeed
    else
      M.MoveDuration := M.MoveTime;
    M.Moving := True;
  end;

  procedure StartRotation(const Dest: TVector3);
  begin
    M.RotFrom := M.Angles;
    M.RotTo := Dest;
    M.RotStart := FScriptNow;
    M.RotDuration := M.MoveTime;
    M.Rotating := True;
    M.RotContinuous := False;
  end;

  function DoorOf(const AE: TD3MapEntity): TD3Mover;
  begin
    for Result in FMovers do
      if (Result.Brush.Entity = AE) and (Result.Kind = mkDoor) then
        Exit;
    Result := nil;
  end;

begin
  Result := True;
  N := Event.Name;

  { sys events }
  if Target = 0 then
  begin
    if N = 'trigger' then
    begin
      E := HandleEntity(Args[0].E);
      if E <> nil then
        Activate(E);
    end else
    if N = 'getEntity' then
      EventResult := D3EntityValue(ScriptFindEntity(Args[0].S))
    else
    if (N = 'setcvar') or (N = 'getcvar') then
      // cvars are not shared with scripts: getcvar returns ""
    else
    if N = 'fadeIn' then
      StartFade(Vector4(Args[0].V, 0), ArgF(1))
    else
    if N = 'fadeOut' then
      StartFade(Vector4(Args[0].V, 1), ArgF(1))
    else
    if N = 'fadeTo' then
      StartFade(Vector4(Args[0].V, ArgF(1)), ArgF(2))
    else
    if N = 'setShaderParm' then
      { idThread::Event_SetShaderParm: a global shader parameter }
      SetShaderGlobal(Round(ArgF(0)), ArgF(1))
    else
    if N = 'setCamera' then
    begin
      E := HandleEntity(Args[0].E);
      if E <> nil then
        StartCamera(E);
    end else
    if N = 'randomInt' then
      { d3xp's sys.randomInt( range ): 0 .. range - 1 }
      EventResult := D3FloatValue(Random(Max(1, Round(ArgF(0)))))
    else
    if N = 'precacheGui' then
      { GUIs load when a surface shows them }
    else
    if N = 'influenceActive' then
      EventResult := D3FloatValue(0)
    else
    if N = 'firstPerson' then
    begin
      FCameraEntity := nil;
      FCameraAnim := nil;
    end else
      Result := False;
    Exit;
  end;

  if Target = WeaponHandle then
  begin
    if (FWeapon = nil) or not FWeapon.Scripted then
      Exit(False);
    Exit(WeaponEvent(FWeapon, Thread, N, Args, EventResult));
  end;

  if Target = HeldProjectileHandle then
  begin
    { the weapon's held projectile (createProjectile) }
    case N of
      'startSound':
        if (FWeapon <> nil) and (FWeapon.HeldProjectile <> nil) then
        begin
          Def := Decls.EntityDef(FWeapon.ProjectileDef);
          if Def <> nil then
            PlaySoundAt(Def.Values[D3ValueToString(Args[0])], FWeapon.HeldProjectile.Position);
        end;
      'remove':
        DropHeldProjectile(FWeapon);
      'show', 'hide', 'unbind', 'bind', 'bindToJoint', 'setOrigin', 'setAngles':
        ;
      else
        Result := False;
    end;
    Exit;
  end;

  if Target = PlayerHandle then
  begin
    case N of
      'getOrigin', 'getWorldOrigin':
        EventResult := D3VectorValue(CgeToD3(PlayerFeet));
      'getName': EventResult := D3StringValue('player1');
      'getHealth': EventResult := D3FloatValue(Health);
      { idEntity::Event_StartSoundShader on the player (erebus6's cough):
        the sound at the eye; startSound names a key of the player's def }
      'startSoundShader':
        begin
          WritelnLog('Doom3World', 'Player sound shader %s', [D3ValueToString(Args[0])]);
          PlaySoundAt(D3ValueToString(Args[0]), FPlayerEye);
        end;
      'startSound': PlayerSound(D3ValueToString(Args[0]));
      { idPlayer::Event_EnableWeapon / DisableWeapon / SelectWeapon }
      'enableWeapon': FWeaponsDisabled := False;
      'disableWeapon': FWeaponsDisabled := True;
      { Resurrection of Evil's idPlayer::Event_ToggleBloom /
        Event_SetBloomParms (erebus1's hell visions) }
      'toggleBloom':
        begin
          FBloomEnabled := D3ValueToFloat(Args[0]) <> 0;
          WritelnLog('Doom3World', 'Bloom %s (intensity %s)',
            [BoolToStr(FBloomEnabled, 'on', 'off'), FormatFloat('0.###', FBloomIntensity)]);
        end;
      'setBloomParms':
        begin
          FBloomSpeed := D3ValueToFloat(Args[0]);
          FBloomIntensity := D3ValueToFloat(Args[1]);
        end;
      'selectWeapon':
        if WeaponSlot(D3ValueToString(Args[0])) >= 0 then
          SelectWeapon(WeaponSlot(D3ValueToString(Args[0])));
      else
        Result := False;
    end;
    Exit;
  end;
  E := HandleEntity(Target);
  if E = nil then
    Exit(False);
  if (FindActor(Target) <> nil) and ActorEvent(FindActor(Target), Thread, N, Args, EventResult) then
    Exit(True);
  if (EmitterEntityOf(E) <> nil) and ((N = 'setOrigin') or (N = 'setWorldOrigin') or
     (N = 'getOrigin') or (N = 'getWorldOrigin') or (N = 'setShaderParm')) then
  begin
    { a particle emitter entity (a script spawns the wraith's
      wraith_spawneffect): where it is, and SHADERPARM_TIMEOFFSET (4) is
      minus the time its particles count from (it plays again) }
    case N of
      'setOrigin', 'setWorldOrigin':
        begin
          EmitterEntityOf(E).Emitter.Origin := Args[0].V;
          E.SetValue('origin', Format('%g %g %g', [Args[0].V.X, Args[0].V.Y, Args[0].V.Z], DefaultFormatSettings));
        end;
      'getOrigin', 'getWorldOrigin':
        EventResult := D3VectorValue(EmitterEntityOf(E).Emitter.Origin);
      else
        if Round(ArgF(0)) = 4 then
        begin
          EmitterEntityOf(E).Emitter.StartTime := -ArgF(1);
          EmitterEntityOf(E).Emitter.Stopped := False;
        end;
    end;
    Exit(True);
  end;
  if MoveableOf(E) <> nil then
  begin
    { idMoveable / idEntity physics events }
    if N = 'setLinearVelocity' then
    begin
      MoveableOf(E).Velocity := Args[0].V;
      MoveableOf(E).AtRest := MoveableOf(E).Velocity.IsZero;
      Exit(True);
    end;
    if N = 'getLinearVelocity' then
    begin
      EventResult := D3VectorValue(MoveableOf(E).Velocity);
      Exit(True);
    end;
    if N = 'enableDamage' then
    begin
      { idMoveable::Event_EnableDamage: on (or off) for 2.5 s }
      MoveableOf(E).CanDamage := ArgF(0) <> 0;
      MoveableOf(E).DamageUntil := FTime + 2.5;
      Exit(True);
    end;
    if N = 'isAtRest' then
    begin
      EventResult := D3FloatValue(Ord(MoveableOf(E).AtRest));
      Exit(True);
    end;
  end;
  if (N = 'enable') or (N = 'disable') then
  begin
    { idTrigger::Event_Enable / Event_Disable }
    for Trig in FTriggers do
      if Trig.Entity = E then
      begin
        Trig.Disabled := N = 'disable';
        Exit(True);
      end;
  end;
  if (N = 'markUsed') and (CombatNodeOf(E) <> nil) then
  begin
    { idCombatNode::Event_MarkUsed: use_once nodes turn off }
    if CombatNodeOf(E).UseOnce then
      CombatNodeOf(E).Disabled := True;
    Exit(True);
  end;
  if N = 'randomPath' then
  begin
    { idEntity::Event_RandomPath: one of its targets that is a path_* }
    Count := 0;
    for I := 0 to E.Pairs.Count - 1 do
    begin
      Key := LowerCase(E.Pairs.Names[I]);
      if (Copy(Key, 1, 6) <> 'target') or
         ((Length(Key) > 6) and not CharInSet(Key[7], ['0'..'9'])) then
        Continue;
      Other := FindEntity(E.Pairs.ValueFromIndex[I]);
      if (Other <> nil) and (Copy(LowerCase(Other.ClassName_), 1, 5) = 'path_') then
      begin
        Inc(Count);
        { reservoir choice among them }
        if Random(Count) = 0 then
          EventResult := D3EntityValue(EntityHandle(Other));
      end;
    end;
    Exit;
  end;
  Light := -1;
  if SameText(E.ClassName_, 'light') then
    Light := FMap.FindLight(E.Name);

  { all entities }
  if N = 'getName' then
    EventResult := D3StringValue(E.Name)
  else
  if N = 'activate' then
    Activate(E)
  else
  if N = 'startFx' then
  begin
    { idEntity::Event_StartFx: an FX at the entity (no FX entity here) }
    StartFx(Args[0].S, EntityOriginNow(E), E.Rotation, E);
    EventResult := D3EntityValue(0);
  end else
  if (N = 'getKey') or (N = 'getFloatKey') or (N = 'getIntKey') or
     (N = 'getBoolKey') or (N = 'getVectorKey') or (N = 'getEntityKey') then
  begin
    Key := Args[0].S;
    case N of
      'getKey': EventResult := D3StringValue(E.Value(Key));
      'getFloatKey': EventResult := D3FloatValue(E.FloatValue(Key));
      'getIntKey': EventResult := D3FloatValue(Trunc(E.FloatValue(Key)));
      'getBoolKey': EventResult := D3FloatValue(Ord(E.FloatValue(Key) <> 0));
      'getVectorKey': EventResult := D3VectorValue(E.VectorValue(Key, TVector3.Zero));
      else EventResult := D3EntityValue(ScriptFindEntity(E.Value(Key)));
    end;
  end else
  if N = 'setKey' then
    E.SetValue(Args[0].S, Args[1].S)
  else
  if N = 'getNextKey' then
  begin
    { the first key starting with Args[0] after the key Args[1] ('' = from
      the start), '' when there's no more }
    Count := -1;
    if Args[1].S <> '' then
      Count := E.Pairs.IndexOfName(Args[1].S);
    EventResult := D3StringValue('');
    for I := Count + 1 to E.Pairs.Count - 1 do
      if SameText(Copy(E.Pairs.Names[I], 1, Length(Args[0].S)), Args[0].S) then
      begin
        EventResult := D3StringValue(E.Pairs.Names[I]);
        Break;
      end;
  end else
  if N = 'setGuiParm' then
    FMap.SetGuiParm(E, Args[0].S, D3ValueToString(Args[1]))
  else
  if (N = 'numTargets') or (N = 'getTarget') then
  begin
    Count := 0;
    for I := 0 to E.Pairs.Count - 1 do
    begin
      Key := LowerCase(E.Pairs.Names[I]);
      if (Copy(Key, 1, 6) <> 'target') or
         ((Length(Key) > 6) and not CharInSet(Key[7], ['0'..'9'])) then
        Continue;
      Other := FindEntity(E.Pairs.ValueFromIndex[I]);
      if Other = nil then
        Continue;
      if (N = 'getTarget') and (Count = Round(ArgF(0))) then
      begin
        EventResult := D3EntityValue(EntityHandle(Other));
        Exit;
      end;
      Inc(Count);
    end;
    if N = 'numTargets' then
      EventResult := D3FloatValue(Count);
  end else
  { idLight's events on a light a script spawned }
  if (ScriptLightOf(E.Name) <> nil) and
     ScriptLightEvent(ScriptLightOf(E.Name), N, Args, EventResult) then
  else
  if (N = 'hide') or (N = 'show') or (N = 'isHidden') or (N = 'remove') then
  begin
    if N = 'remove' then
    begin
      RemoveEntity(E);
      Exit;
    end;
    if Light >= 0 then
    begin
      if N = 'isHidden' then
        EventResult := D3FloatValue(Ord(not FMap.Light(Light).StartOn))
      else
        FMap.SetLightOn(Light, N = 'show');
      Exit;
    end;
    B := FMap.FindBrush(E.Name);
    ME := FMap.FindModelEntity(E.Name);
    if N = 'isHidden' then
    begin
      if B <> nil then
        EventResult := D3FloatValue(Ord(B.Hidden))
      else
      if ME <> nil then
        EventResult := D3FloatValue(Ord(ME.Hidden));
      Exit;
    end;
    if B <> nil then
      B.SetHidden(N = 'hide');
    if ME <> nil then
    begin
      ME.Hidden := N = 'hide';
      ME.Holder.Exists := not ME.Hidden;
    end;
    if EmitterEntityOf(E) <> nil then
    begin
      EmitterEntityOf(E).On := N = 'show';
      EmitterEntityOf(E).Emitter.Enabled := N = 'show';
    end;
  end else

  { lights }
  if (Light >= 0) and ((N = 'On') or (N = 'Off')) then
    FMap.SetLightOn(Light, N = 'On')
  else
  { a light of a spectrum (deltax's vision lights): it lights only
    surfaces of its spectrum, which the map's own surfaces aren't (the
    x-ray view's lights are on all the time); switching it changes nothing
    here }
  if (Light < 0) and SameText(E.ClassName_, 'light') and
     ((N = 'On') or (N = 'Off') or (N = 'fadeOutLight') or (N = 'fadeInLight')) and
     (Decls.Material(E.Value('texture')) <> nil) and (Decls.Material(E.Value('texture')).Spectrum <> 0) then
  else
  if (Light >= 0) and (FMap.Light(Light).Fog >= 0) and ((N = 'fadeOutLight') or (N = 'fadeInLight')) then
    FadeFog(E, N = 'fadeInLight', ArgF(0))
  else
  if (Light >= 0) and (N = 'fadeOutLight') then
    FadeLight(Light, 0, ArgF(0))
  else
  if (Light >= 0) and (N = 'fadeInLight') then
  begin
    { an off light comes on dark, then brightens }
    if not FMap.Light(Light).StartOn then
    begin
      FMap.SetLightFade(Light, 0);
      FMap.SetLightOn(Light, True);
    end;
    FadeLight(Light, 1, ArgF(0));
  end else
  if (N = 'startSoundShader') or (N = 'startSound') then
  begin
    { startSound names an entity key holding the shader (snd_...) }
    if N = 'startSound' then
      Key := E.Value(Args[0].S)
    else
      Key := Args[0].S;
    EventResult := D3FloatValue(StartScriptSound(Target, Key, Round(ArgF(1))));
  end else
  if N = 'stopSound' then
    StopScriptSound(Target, Round(ArgF(0)))
  else
  if N = 'fadeSound' then
    FadeScriptSound(E, Target, Round(ArgF(0)), ArgF(1), ArgF(2))
  else
  { idLight::Event_SetShader on a map light (le_underground2's lamps) }
  if (Light >= 0) and (N = 'setShader') then
  begin
    WritelnLog('Doom3World', 'Light %s shader %s', [E.Name, D3ValueToString(Args[0])]);
    FMap.SetLightShader(Light, D3ValueToString(Args[0]));
  end else
  if (Light >= 0) and (N = 'setColor') then
  begin
    FMap.SetLightParm(Light, 0, ArgF(0));
    FMap.SetLightParm(Light, 1, ArgF(1));
    FMap.SetLightParm(Light, 2, ArgF(2));
  end else
  if (Light >= 0) and ((N = 'setShaderParm') or (N = 'setLightParm')) then
    FMap.SetLightParm(Light, Round(ArgF(0)), ArgF(1))
  else
  { idLight's events on another entity: Doom 3 ignores an event the class
    doesn't respond to (idClass::ProcessEventArgPtr); delta1's holograms }
  if (Light < 0) and ((N = 'setLightParm') or (N = 'setLightParms') or (N = 'setRadius') or
     (N = 'setRadiusXYZ')) then
  else

  { idEntity::SetModel on a brush entity (a mover a script spawned) }
  if (N = 'setModel') and (Light < 0) and (FMap.FindBrush(E.Name) <> nil) then
  begin
    if not FMap.SetBrushModel(FMap.FindBrush(E.Name), D3ValueToString(Args[0])) then
      Unsupported(Format('setModel "%s" on %s (not a .proc model)', [D3ValueToString(Args[0]), E.Name]));
  end else

  { shader parameters of brush entities, static models and md5 models
    (their heads too): their materials' stage colors (parm0..11) and "if"
    conditions read them }
  if (Light < 0) and (EntityParms(E) <> nil) and
     ((N = 'setColor') or (N = 'setShaderParm') or (N = 'setShaderParms') or
      (N = 'getShaderParm') or (N = 'getColor')) then
  begin
    P := EntityParms(E);
    case N of
      'setColor':
        for I := 0 to 2 do
          SetEntityParm(E, I, ArgF(I));
      'setShaderParm':
        SetEntityParm(E, Round(ArgF(0)), ArgF(1));
      'setShaderParms':
        { idEntity::SetShaderParms( parm0, parm1, parm2, parm3 ) }
        for I := 0 to 3 do
          SetEntityParm(E, I, ArgF(I));
      'getColor':
        EventResult := D3VectorValue(Vector3(P.Parms[0], P.Parms[1], P.Parms[2]));
      else
        if (Round(ArgF(0)) >= 0) and (Round(ArgF(0)) <= 11) then
          EventResult := D3FloatValue(P.Parms[Round(ArgF(0))]);
    end;
  end else

  { doors (idDoor) }
  if (DoorOf(E) <> nil) and ((N = 'open') or (N = 'close') or (N = 'lock') or
     (N = 'isOpen') or (N = 'isLocked') or (N = 'enable') or (N = 'disable')) then
  begin
    Door := DoorOf(E);
    case N of
      'open': OpenTeam(Door);
      'close': CloseTeam(Door);
      'lock': LockTeam(Door, ArgF(0) <> 0);
      { idMover_Binary::Enable: a disabled door ignores touches and
        activation (Use_BinaryMover), a script still opens it }
      'enable': Door.Disabled := False;
      'disable': Door.Disabled := True;
      'isOpen': EventResult := D3FloatValue(Ord(Door.State <> dsClosed));
      else EventResult := D3FloatValue(Ord(Door.Locked));
    end;
  end else

  { binding }
  if (N = 'bindToJoint') and (TransformOf(E.Name) = nil) and (FMap.FindLight(E.Name) >= 0) and
     (HandleEntity(Args[0].E) <> nil) then
    { a map light on a joint (alphalabs3's crane_light on the claw) }
    AddLightBinding(FMap.FindLight(E.Name), HandleEntity(Args[0].E).Name, D3ValueToString(Args[1]),
      D3ValueToFloat(Args[2]) <> 0, TMatrix4.Identity, False)
  else
  { idAFEntity_ClawFourFingers::Event_SetFingerAngle / Event_StopFingers }
  if ((N = 'setFingerAngle') or (N = 'stopFingers')) and (ClawIndex(FMap.FindModelEntity(E.Name)) >= 0) then
  begin
    I := ClawIndex(FMap.FindModelEntity(E.Name));
    if N = 'setFingerAngle' then
      FClaws[I].Target := ArgF(0)
    else
      FClaws[I].Target := FClaws[I].Angle;
  end else
  if N = 'bindToJoint' then
  begin
    { bindToJoint( master, joint, orientated ) }
    Other := HandleEntity(Args[0].E);
    { a trigger volume rides with the joint }
    if (Other <> nil) and (TransformOf(E.Name) = nil) and (FMap.FindModelEntity(Other.Name) <> nil) and
       BindTrigger(E, FMap.FindModelEntity(Other.Name).Holder, FMap.FindModelEntity(Other.Name),
         D3ValueToString(Args[1]), D3ValueToFloat(Args[2]) <> 0) then
      WritelnLog('Doom3World', 'Trigger volume %s bound to %s, joint %s', [E.Name, Other.Name, D3ValueToString(Args[1])])
    else
    if (Other <> nil) and not BindToJoint(TransformOf(E.Name), FMap.FindModelEntity(Other.Name),
       D3ValueToString(Args[1]), D3ValueToFloat(Args[2]) <> 0) then
      WritelnLog('Doom3World', 'bindToJoint: %s has no joint "%s" (%s)', [Other.Name, D3ValueToString(Args[1]), E.Name]);
    if FScriptMovers.TryGetValue(Target, M) and (FindBinding(M.Transform) <> nil) then
      D3PlacementFromMatrix(FindBinding(M.Transform).ChildInParent, M.Origin, M.Angles);
  end else
  if (N = 'bind') or (N = 'bindPosition') then
  begin
    Other := HandleEntity(Args[0].E);
    if Other <> nil then
    begin
      { a map light rides with the master from now on (recycling2's lift
        lamp, mc_underground's fly_around_light) }
      if (FMap.FindLight(E.Name) >= 0) and (TransformOf(Other.Name) <> nil) then
      begin
        AddLightBinding(FMap.FindLight(E.Name), Other.Name, '', N = 'bind', TMatrix4.Identity, False);
        WritelnLog('Doom3World', 'Light %s bound to %s', [E.Name, Other.Name]);
      end;
      { a trigger volume rides with the master from now on }
      if (TransformOf(E.Name) = nil) and (TransformOf(Other.Name) <> nil) and
         BindTrigger(E, TransformOf(Other.Name)) then
        WritelnLog('Doom3World', 'Trigger volume %s bound to %s', [E.Name, Other.Name]);
      Bind(TransformOf(E.Name), TransformOf(Other.Name));
      { a script mover's origin and angles become relative to the master }
      if FScriptMovers.TryGetValue(Target, M) and (FindBinding(M.Transform) <> nil) then
        D3PlacementFromMatrix(FindBinding(M.Transform).ChildInParent, M.Origin, M.Angles);
    end;
  end else
  if (N = 'unbind') or (N = 'removeBinds') then
  begin
    if N = 'unbind' then
    begin
      for I := High(FLightBindings) downto 0 do
        if FLightBindings[I].Light = FMap.FindLight(E.Name) then
          Delete(FLightBindings, I, 1);
      if TransformOf(E.Name) = nil then
        BindTrigger(E, nil);
      Unbind(TransformOf(E.Name));
      if FScriptMovers.TryGetValue(Target, M) then
        D3PlacementFromMatrix(M.Transform.Transform, M.Origin, M.Angles);
    end;
  end else

  { idMover }
  begin
    M := ScriptMover(Target);
    if M = nil then
      Exit(False);
    case N of
      'time': M.MoveTime := ArgF(0);
      'speed': M.MoveSpeed := ArgF(0);
      'accelTime': M.AccelTime := ArgF(0);
      'decelTime': M.DecelTime := ArgF(0);
      'move': StartMove(M.Origin + MoveDirVector(ArgF(0), M.Angles) * ArgF(1));
      'moveTo':
        begin
          Other := HandleEntity(Args[0].E);
          if Other <> nil then
            StartMove(Other.Origin);
        end;
      'moveToPos': StartMove(Args[0].V);
      'rotateOnce': StartRotation(M.Angles + Args[0].V);
      'rotateTo': StartRotation(Args[0].V);
      'rotateUpTo', 'rotateDownTo':
        begin
          M.RotTo := M.Angles;
          M.RotTo.Data[EnsureRange(Round(ArgF(0)), 0, 2)] := ArgF(1);
          StartRotation(M.RotTo);
        end;
      'rotate':
        begin
          { degrees per second around each axis, until stopped }
          { idMover::Event_Rotate: linear from now, the script's tic
            (FScriptNow: delta1's reactor ramps its rings' speed a tic at
            a time) }
          if M.Rotating and M.RotContinuous and FrameTics then
            M.RotFrom := M.RotFrom + M.RotSpeed * (FScriptNow - M.RotStart)
          else
            M.RotFrom := M.Angles;
          M.RotSpeed := Args[0].V;
          M.RotStart := Iff(FrameTics, FScriptNow, FTime);
          M.Rotating := True;
          M.RotContinuous := True;
        end;
      'stopMoving', 'stopSpline':
        begin
          M.Moving := False;
          M.Bobbing := False;
          M.Spline := nil;
        end;
      'bob':
        begin
          { bob( speed, phase, depth ): EXTRAPOLATION_DECELSINE | NOSTOP
            from the origin, delta depth * 2 over speed * 0.5 s, started
            speed * phase seconds ago }
          if ArgF(0) > 0 then
          begin
            M.Moving := False;
            M.Bobbing := True;
            M.BobBase := M.Origin;
            M.BobAmplitude := Args[2].V * 2;
            M.BobQuarter := ArgF(0) * 0.5;
            M.BobStart := FTime - ArgF(0) * ArgF(1);
          end;
        end;
      'startSpline':
        begin
          Other := HandleEntity(Args[0].E);
          if Other <> nil then
          begin
            { the curve_* key of the spline entity (idCurve_NURBS,
              CatmullRomSpline...), in map coordinates }
            M.Spline := nil;
            for I := 0 to Other.Pairs.Count - 1 do
              if Copy(LowerCase(Other.Pairs.Names[I]), 1, 6) = 'curve_' then
                M.Spline := ParseCurve(Other.Pairs.ValueFromIndex[I]);
            if Length(M.Spline) > 1 then
            begin
              Dist := 0;
              for I := 1 to High(M.Spline) do
                Dist := Dist + (M.Spline[I] - M.Spline[I - 1]).Length;
              M.SplineLengths := nil;
              if GetEnvironmentVariable('CD3_SPLINE_ARC') <> '0' then
              begin
                SetLength(M.SplineLengths, SplineSteps + 1);
                M.SplineLengths[0] := 0;
                for I := 1 to SplineSteps do
                  M.SplineLengths[I] := M.SplineLengths[I - 1] +
                    (SplinePoint(M.Spline, I / SplineSteps) - SplinePoint(M.Spline, (I - 1) / SplineSteps)).Length;
                { a speed is along the curve's own length }
                Dist := M.SplineLengths[SplineSteps];
              end;
              M.MoveStart := FTime;
              if M.MoveSpeed > 0 then
                M.MoveDuration := Dist / M.MoveSpeed
              else
                M.MoveDuration := M.MoveTime;
              M.SplineYaw0 := SplineYaw(M.Spline, 0);
              M.SplineAngleYaw0 := M.Angles.Y;
              M.Moving := True;
            end else
              M.Spline := nil;
          end;
        end;
      'removeInitialSplineAngles':
        { the mover keeps its own angles plus the curve's turn }
        ;
      'stopRotating':
        begin
          M.Rotating := False;
          M.Swaying := False;
        end;
      'isMoving': EventResult := D3FloatValue(Ord(M.Moving));
      'isRotating': EventResult := D3FloatValue(Ord(M.Rotating));
      'getOrigin': EventResult := D3VectorValue(M.Origin);
      'getWorldOrigin': EventResult := D3VectorValue(CgeToD3(M.Transform.WorldTranslation));
      'getAngles': EventResult := D3VectorValue(M.Angles);
      'setOrigin', 'setWorldOrigin':
        begin
          { setWorldOrigin is the same for an unbound mover }
          M.Moving := False;
          M.Bobbing := False;
          M.Origin := Args[0].V;
          ApplyScriptMover(M);
        end;
      'restorePosition':
        begin
          { back where it spawned (idEntity::Event_RestorePosition) }
          M.Moving := False;
          M.Bobbing := False;
          M.Rotating := False;
          M.Swaying := False;
          M.Origin := M.SpawnOrigin;
          M.Angles := M.SpawnAngles;
          ApplyScriptMover(M);
        end;
      'sway':
        begin
          { sway( speed, phase, depth ): idMover::Event_Sway, an
            EXTRAPOLATION_DECELSINE | NOSTOP of the angles: base +
            sin(t / duration * pi / 2) * duration * sqrt(1/2) * angSpeed,
            angSpeed = depth / (duration * sqrt(1/2)), so the amplitude is
            depth; its start is phase * duration of the game's time, not
            the call's (the extrapolation's startTime). mc_underground's
            swinging lamp swung sqrt(2) times as far, in another phase
            (view 7). Env CD3_SWAY_OLD=1: the old amplitude and start. }
          if (ArgF(0) > 0) and not Args[2].V.IsZero then
          begin
            M.Rotating := False;
            M.Swaying := True;
            M.SwayBase := M.Angles;
            M.SwayQuarter := Args[2].V.Length / ArgF(0);
            if GetEnvironmentVariable('CD3_SWAY_OLD') = '1' then
            begin
              M.SwayAmplitude := Args[2].V * Sqrt(2);
              M.SwayStart := FTime;
            end else
            begin
              M.SwayAmplitude := Args[2].V;
              M.SwayStart := ArgF(1) * M.SwayQuarter;
            end;
          end;
        end;
      'setAngles':
        begin
          M.Rotating := False;
          M.Angles := Args[0].V;
          ApplyScriptMover(M);
        end;
      else
        Result := False;
    end;
  end;
end;

function TD3Game.Fire(const Origin, Dir: TVector3): Boolean;
var
  WallDist, BestDist: Single;
  Best: TD3Monster;
  Hit: TCastleTransform;
  D: TVector3;
  HitName: String;
begin
  { the built-in pistol: hitscan, PistolDamage every PistolDelay }
  Result := False;
  if (FFireCooldown > 0) or PlayerDead then
    Exit;
  FFireCooldown := PistolDelay;
  SinceFire := 0;
  Result := True;
  D := Dir.Normalize;
  Hit := FMap.World.WorldRayCast(Origin, D, WallDist);
  if Hit = nil then
    WallDist := MaxSingle;
  Best := RayMonster(Origin, D, WallDist, BestDist);
  if Best <> nil then
    HitName := 'hit ' + Best.Model.Entity.Name
  else
    HitName := 'missed';
  if Hit <> nil then
    WritelnLog('Doom3World', 'Shot: wall %.0f (%s), monster %s', [WallDist, Hit.Name, HitName])
  else
    WritelnLog('Doom3World', 'Shot: no wall, monster %s', [HitName]);
  if Best <> nil then
    DamageMonster(Best, PistolDamage);
end;

function TD3Game.TalkCandidate(const Origin, Dir: TVector3; const MaxDistance: Single): TD3Actor;
var
  A: TD3Actor;
  ToActor, D: TVector3;
  T, BestT: Single;
begin
  { a character in front of the view, within reach, ready to talk
    (TALK_OK): its body from the feet to the head, 32 around }
  Result := nil;
  BestT := MaxDistance;
  if Dir.IsZero then
    Exit;
  D := Dir.Normalize;
  for A in FActors do
  begin
    if (A.Monster <> nil) or not A.Thinking or not A.Model.Holder.Exists or (A.TalkState <> 2) then
      Continue;
    ToActor := A.Model.Holder.Translation + Vector3(0, 48, 0) - Origin;
    T := TVector3.DotProduct(ToActor, D);
    if (T > 0) and (T < BestT) and ((ToActor - D * T).Length < 32) then
    begin
      Result := A;
      BestT := T;
    end;
  end;
end;

procedure TD3Game.TalkTo(const A: TD3Actor);
begin
  { idAI::TalkTo: its script sees AI_TALK }
  A.TalkTarget := PlayerHandle;
  A.SetFlag('AI_TALK', 1);
  WritelnLog('Doom3World', 'Talking to %s', [A.Model.Entity.Name]);
end;

procedure TD3Game.UpdateTalkFocus;
var
  A: TD3Actor;
  Down: Boolean;
begin
  { idPlayer::UpdateFocus: characters within 80 of the eye, not while a GUI
    has the focus }
  A := nil;
  if (FMap <> nil) and (FGuiFocus = nil) and not PlayerDead and not CinematicActive then
    A := TalkCandidate(FPlayerEye, PlayerViewDir, GuiFocusDistance);
  if A <> FTalkFocus then
  begin
    FTalkFocus := A;
    FTalkAttackDown := Attack or (FAttackPulse > 0);
    if A <> nil then
      WritelnLog('Doom3World', 'Talk focus: %s', [A.Model.Entity.Name])
    else
      WritelnLog('Doom3World', 'Talk focus lost');
  end;
  if FTalkFocus = nil then
    Exit;
  { idPlayer::Weapon_NPC: the attack button talks }
  Down := (Attack or (FAttackPulse > 0)) and not PlayerDead;
  if Down and not FTalkAttackDown then
  begin
    TalkTo(FTalkFocus);
    FAttackPulse := 0;
  end;
  FTalkAttackDown := Down;
end;

procedure TD3Game.Use(const Origin, Dir: TVector3);
const
  TalkDistance = 128;
var
  Mover: TD3Mover;
  Ray: TBox3D;
  Best: TD3Actor;
begin
  Best := TalkCandidate(Origin, Dir, TalkDistance);
  if Best <> nil then
  begin
    TalkTo(Best);
    Exit;
  end;
  Ray := TBox3D.Empty;
  Ray.Include(Origin);
  Ray.Include(Origin + Dir.Normalize * 96);
  for Mover in FMovers do
    if (Mover.Kind = mkDoor) and Mover.Brush.Scene.WorldBoundingBox.Collision(Ray) then
    begin
      if Mover.Locked then
        Message('Locked')
      else
        Mover.Open;
    end;
end;

procedure TD3Game.DamagePlayer(const Amount: Integer);
begin
  DamagePlayer(Amount, '', TVector3.Zero);
end;

procedure TD3Game.PlayerSound(const Key: String);
begin
  if (FPlayerDef = nil) or (FPlayerDef.Values[Key] = '') then
    Exit;
  LastPlayerSound := Key;
  WritelnLog('Doom3World', 'Player sound %s (%s)', [Key, FPlayerDef.Values[Key]]);
  PlaySoundAt(FPlayerDef.Values[Key], FPlayerEye);
end;

class function TD3Game.ArmorSaves(const Amount, ArmorLeft: Integer; const NoArmor: Boolean): Integer;
var
  { in float like Doom 3 (dhewm3's SSE builds): 10 * 0.3f rounds to 3.0 }
  Protection, Saved: Single;
begin
  if NoArmor or (Amount <= 0) or (ArmorLeft <= 0) then
    Exit(0);
  Protection := 0.3;
  Saved := Amount * Protection;
  Result := Min(ArmorLeft, Ceil(Saved));
  if Result >= Amount then
    Result := Amount - 1;
end;

procedure TD3Game.DamagePlayer(const Amount: Integer; const DamageDefName: String;
  const Direction: TVector3);
const
  { idPlayerView's IMPULSE_DELAY: hits closer than this make no new
    effects (the shotgun's pellets) }
  ImpulseDelay = 0.15;
var
  Absorbed, I: Integer;
  Def: TStringList;
  Axis: TMatrix3;
  Local, D: TVector3;
  KickTime, Amp, BlobTime, Scale, DvTime, Knockback: Single;
  Blob: TD3ScreenBlob;
  Info: TD3DamageInfo;
  Gibs: Integer;
begin
  Info := DamageInfo(DamageDefName, Amount);
  if PlayerDead then
    Exit;
  if God and not Info.NoGod then
  begin
    { idPlayer::Damage: god mode saves the health (CalcDamagePoints), the
      knockback still pushes (deltax's objective goes once Bernie's hits
      push the player 64 units off the pad) }
    if not CinematicActive and (DamageDefName <> '') then
      PlayerKnockback(Decls.EntityDef(DamageDefName), Direction);
    Exit;
  end;
  { idPlayer::Damage: nothing hurts the player during a cinematic (enpro's
    opening: an imp clawed the player to death behind the cameras) }
  if CinematicActive then
    Exit;
  if God and FRouteInvulnerable then
  begin
    if FRouteIgnoredDamage.IndexOf(DamageDefName) < 0 then
    begin
      FRouteIgnoredDamage.Add(DamageDefName);
      WritelnLog('Doom3World', 'Route: %s (%d, noGod) ignored at %s',
        [DamageDefName, Amount, CgeToD3(PlayerFeet).ToString]);
    end;
    Exit;
  end;
  { d3xp's invulnerability (the artifact's third power) }
  if PowerUpActive(PowerupInvulnerability) and not Info.NoGod then
    Exit;
  Def := nil;
  if DamageDefName <> '' then
    Def := Decls.EntityDef(DamageDefName);
  { idPlayer::CalcDamagePoints: armor saves ceil(damage * g_armorProtection
    0.3), at most what is left, and leaves at least 1 (noArmor defs none) }
  Absorbed := ArmorSaves(Amount, Armor, Info.NoArmor);
  Dec(Armor, Absorbed);
  if (Absorbed > 0) and (FTime > FLastArmorPulse + 0.2) then
    PlayerSound('snd_hitArmor');
  if Absorbed > 0 then
    FLastArmorPulse := FTime;

  { idPlayerView::DamageImpulse }
  if (Def <> nil) and (FTime >= FLastDamageTime + ImpulseDelay) then
  begin
    { the head kick: forward / back and up / down pitch, sideways yaws
      (half) and rolls; the direction in the player's (yaw only) axes }
    KickTime := StrToFloatDef(Def.Values['kick_time'], 0, DefaultFormatSettings);
    if KickTime > 0 then
    begin
      FKickFinish := FTime + KickTime / 1000;
      Local := TVector3.Zero;
      if not Direction.IsZero then
      begin
        D := CgeToD3(Direction).Normalize;
        Axis := AnglesMatrix(Vector3(0, D3DirYaw(CgeToD3(PlayerViewDir)), 0));
        Local := Vector3(
          TVector3.DotProduct(D, Vector3(Axis.Data[0, 0], Axis.Data[0, 1], Axis.Data[0, 2])),
          TVector3.DotProduct(D, Vector3(Axis.Data[1, 0], Axis.Data[1, 1], Axis.Data[1, 2])),
          TVector3.DotProduct(D, Vector3(Axis.Data[2, 0], Axis.Data[2, 1], Axis.Data[2, 2])));
      end;
      FKickAngles := Vector3(Local.X + Local.Z, Local.Y * 0.5, Local.Y);
      Amp := StrToFloatDef(Def.Values['kick_amplitude'], 0, DefaultFormatSettings);
      if Amp <> 0 then
        FKickAngles := FKickAngles * Amp;
    end;
    { double vision: dv_time (ms) adds up, to 5 s ahead at most }
    DvTime := StrToFloatDef(Def.Values['dv_time'], 0, DefaultFormatSettings);
    if DvTime > 0 then
    begin
      if FDvFinish < FTime then
        FDvFinish := FTime;
      FDvFinish := Min(FDvFinish + DvTime / 1000, FTime + 5);
    end;
    { a screen blob }
    BlobTime := StrToFloatDef(Def.Values['blob_time'], 0, DefaultFormatSettings);
    if (BlobTime > 0) and (Def.Values['mtr_blob'] <> '') then
    begin
      Blob.Material := Def.Values['mtr_blob'];
      Blob.X := StrToFloatDef(Def.Values['blob_x'], 0, DefaultFormatSettings) + Random(64) - 32;
      Blob.Y := StrToFloatDef(Def.Values['blob_y'], 0, DefaultFormatSettings) + Random(64) - 32;
      Scale := (256 + Random(64) - 32) / 256;
      Blob.W := StrToFloatDef(Def.Values['blob_width'], 0, DefaultFormatSettings) * Scale;
      Blob.H := StrToFloatDef(Def.Values['blob_height'], 0, DefaultFormatSettings) * Scale;
      Blob.Start := FTime;
      Blob.Finish := FTime + BlobTime / 1000;
      { idPlayerView has 8 blobs, the oldest is reused }
      for I := High(FBlobs) downto 0 do
        if FBlobs[I].Finish <= FTime then
          Delete(FBlobs, I, 1);
      if Length(FBlobs) >= 8 then
        Delete(FBlobs, 0, 1);
      FBlobs := Concat(FBlobs, [Blob]);
    end;
  end;
  if FTime >= FLastDamageTime + ImpulseDelay then
    FLastDamageTime := FTime;
  if not Direction.IsZero then
    FLastDamageDir := Direction.Normalize;

  PlayerKnockback(Def, Direction);

  Dec(Health, Amount - Absorbed);
  if Health <= 0 then
  begin
    FDeadTime := 0;
    ClearPowerUps;
    { gibbed by a gibbing def when the player def says "gib" (a hard
      hit alone keeps the body, so "kill" and the tests' big hits do): the
      body goes to pieces, no ragdoll }
    if Info.Gib and (FPlayerDef <> nil) and
       (StrToIntDef(FPlayerDef.Values['gib'], 0) <> 0) then
    begin
      FPlayerGibbed := True;
      Gibs := SpawnGibs(nil, FPlayerDef, PlayerFeet + Vector3(0, 32, 0), Direction);
      PlayerSound('snd_gibbed');
      WritelnLog('Doom3World', 'Player gibbed (%s): %d gibs', [DamageDefName, Gibs]);
    end else
      PlayerSound('snd_death');
    Health := 0;
    WritelnLog('Doom3World', 'Player killed by %s (%d)%s', [DamageDefName, Amount,
      BoolToStr(God, ' through god mode (noGod)', '')]);
    Message('You died');
    Exit;
  end;
  { idActor::Pain: a cry by how much health is left, pain_delay apart }
  if FTime >= FPainDebounce then
  begin
    if Health > 75 then
      PlayerSound('snd_pain_small')
    else
    if Health > 50 then
      PlayerSound('snd_pain_medium')
    else
    if Health > 25 then
      PlayerSound('snd_pain_large')
    else
      PlayerSound('snd_pain_huge');
    FPainDebounce := FTime + 0.5;
    if FPlayerDef <> nil then
      FPainDebounce := FTime + StrToFloatDef(FPlayerDef.Values['pain_delay'], 0.5, DefaultFormatSettings);
  end;
end;

class function TD3Game.FallSpeed(const Seconds: Single): Single;
const
  Gravity = 1066;
  FallSpeedMin = 120;
begin
  Result := Max(FallSpeedMin, Gravity * Seconds);
end;

function TD3Game.ScreenBlobs: specialize TArray<TD3ScreenBlob>;
var
  B: TD3ScreenBlob;
begin
  Result := nil;
  for B in FBlobs do
    if B.Finish > FTime then
      Result := Concat(Result, [B]);
end;

function TD3Game.SinceDamage: Single;
begin
  Result := FTime - FLastDamageTime;
end;

procedure TD3Game.PlayerKnockback(const Def: TStringList; const Direction: TVector3);
var
  D: TVector3;
  Knockback: Single;
begin
  { knockback (idPlayer::Damage): the def's "knockback" (20 by default)
    pushes along the force, g_knockback 1000 * knockback / 200 units a
    second. Up more than 10 units a second throws the player off the
    ground (idPhysics_Player::CheckGround); down, the ground takes it. }
  if not Direction.IsZero then
  begin
    Knockback := 20;
    if Def <> nil then
      Knockback := StrToFloatDef(Def.Values['knockback'], 20, DefaultFormatSettings);
    D := CgeToD3(Direction);
    if Knockback <> 0 then
    begin
      FKnockVel := FKnockVel + D.Normalize * (1000 * Knockback / 200);
      { idPhysics_Player::SetKnockBack: no friction for knockback * 2 ms
        (50 to 200), unless a knockback time already runs }
      if FKnockTime <= 0 then
        FKnockTime := EnsureRange(Knockback * 2, 50, 200) / 1000;
      if not FKnockAir and not PlayerJumping and (FKnockVel.Z < 0) then
        FKnockVel.Z := 0;
      if not FKnockAir and (FKnockVel.Z > 10) and not PlayerFlying then
      begin
        FKnockAir := True;
        FKnockRise := 0;
        FKnockPeak := 0;
      end;
    end;
  end;
end;

procedure TD3Game.DamagePlayerByMonster(const Amount: Integer; const DamageDefName: String;
  const Direction: TVector3);
begin
  { berserk; idPlayer::Damage: none from monsters during influences }
  if PowerUpActive(PowerupBerserk) or (FInfluenceLevel <> 0) then
    Exit;
  DamagePlayer(Amount, DamageDefName, Direction);
end;

function TD3Game.PowerUpActive(const Powerup: Integer): Boolean;
begin
  Result := (Powerup >= Low(FPowerupEnd)) and (Powerup <= High(FPowerupEnd)) and
    (FPowerupEnd[Powerup] > FTime);
end;

function TD3Game.PowerUpLeft(const Powerup: Integer): Single;
begin
  if PowerUpActive(Powerup) then
    Result := FPowerupEnd[Powerup] - FTime
  else
    Result := 0;
end;

procedure TD3Game.ClearPowerUps;
var
  I: Integer;
begin
  for I := Low(FPowerupEnd) to High(FPowerupEnd) do
    FPowerupEnd[I] := 0;
end;

procedure TD3Game.ClearPowerUp(const Powerup: Integer);
begin
  if (Powerup < Low(FPowerupEnd)) or (Powerup > High(FPowerupEnd)) or (FPowerupEnd[Powerup] = 0) then
    Exit;
  FPowerupEnd[Powerup] := 0;
  WritelnLog('Doom3World', 'Powerup %d cleared', [Powerup]);
end;

function TD3Game.HudPowerupPercent: Integer;
begin
  { hudPowerup is ENVIROTIME, hudPowerupDuration fixed at 60 s }
  if PlayerDead or not PowerUpActive(PowerupEnvirotime) then
    Result := -1
  else
    Result := Round(100 * Min(60, PowerUpLeft(PowerupEnvirotime)) / 60);
end;

function TD3Game.HudPowerupSeconds: Integer;
begin
  Result := Trunc(PowerUpLeft(PowerupEnvirotime));
end;

function TD3Game.EnviroSuitOn: Boolean;
begin
  Result := PowerUpActive(PowerupEnvirosuit) and not PlayerDead;
end;

procedure TD3Game.UpdatePowerUps;
var
  I: Integer;
begin
  { idPlayer::UpdatePowerUps: ended ones are cleared (their end time
    stays for the log) }
  for I := Low(FPowerupEnd) to High(FPowerupEnd) do
    if (FPowerupEnd[I] > 0) and (FPowerupEnd[I] <= FTime) then
    begin
      WritelnLog('Doom3World', 'Powerup %d ended', [I]);
      FPowerupEnd[I] := 0;
    end;
end;

function TD3Game.SpeedModifier: Single;
begin
  if PowerUpActive(PowerupBerserk) then
    Result := 1.7
  else
    Result := 1;
  { idPlayer: influenceLevel 3 slows the player to a third, 2 stops it }
  if FInfluenceLevel = 3 then
    Result := Result * 0.33
  else
  if FInfluenceLevel = 2 then
    Result := Result * 0.001;
end;

function TD3Game.GivePowerUp(const Powerup: Integer; const Seconds: Single): Boolean;
const
  DefNames: array [PowerupBerserk..PowerupEnvirotime] of String =
    ('powerup_berserk', 'powerup_invisibility', 'powerup_megahealth', 'powerup_adrenaline',
     'powerup_invulnerability', 'powerup_helltime', 'powerup_envirosuit', 'powerup_envirotime');
var
  Duration: Single;
  Def: TStringList;
begin
  Result := False;
  if PlayerDead then
    Exit;
  if (Powerup < Low(FPowerupEnd)) or (Powerup > High(FPowerupEnd)) then
  begin
    WritelnWarning('Doom3World', 'Player given power up %d which is out of range', [Powerup]);
    Exit;
  end;
  Def := Decls.EntityDef(DefNames[Powerup]);
  Duration := Seconds;
  if (Duration <= 0) and (Def <> nil) then
    Duration := StrToFloatDef(Def.Values['time'], 30, DefaultFormatSettings);
  if Duration <= 0 then
    Duration := 30;
  if Powerup <> PowerupMegaHealth then
    FPowerupEnd[Powerup] := FTime + Duration;
  case Powerup of
    PowerupBerserk:
      begin
        PlayerSound('snd_berserk_third');
        { the fists (d3xp: the artifact's berserk keeps the weapon) }
        if not PowerUpActive(PowerupHelltime) then
          SelectWeapon(0);
      end;
    PowerupHelltime:
      PlayerSound('snd_helltime_start');
    PowerupInvulnerability:
      PlayerSound('snd_invulnerable');
    PowerupInvisibility:
      PlayerSound('snd_invisibility');
    PowerupAdrenaline:
      begin
        { idPlayer::GivePowerUp: stamina 100, no draining while it lasts }
        PlayerSound('snd_adrenaline');
        FStamina := 100;
      end;
    PowerupMegaHealth:
      begin
        PlayerSound('snd_megahealth');
        Health := 200;
        if Def <> nil then
          Health := StrToIntDef(Def.Values['inv_health'], 200);
      end;
  end;
  WritelnLog('Doom3World', 'Powerup %s for %.0f s', [DefNames[Powerup], Duration]);
  Result := True;
end;

function TD3Game.DoubleVisionShift: Single;
var
  Offset, Scale: Single;
begin
  { idPlayerView::DoubleVision with g_dvAmplitude 0.001, g_dvFrequency 0.5:
    the ms left times the amplitude (half the screen at most), wobbling }
  Result := 0;
  if PlayerDead or (FTime >= FDvFinish) then
    Exit;
  Offset := (FDvFinish - FTime) * 1000;
  Scale := Min(0.5, Offset * 0.001);
  Result := Abs(Scale * Sin(Sqrt(Offset) * 0.5));
end;

function TD3Game.ArmorPulse: Single;
var
  T: Single;
begin
  T := (FTime - FLastArmorPulse) / 0.25;
  if (T >= 0) and (T < 1) then
    Result := 1 - T
  else
    Result := 0;
end;

function TD3Game.KnockbackMove(const SecondsPassed: Single): TVector3;
const
  { pm_friction, pm_stopspeed, gravity }
  Friction = 6;
  StopSpeed = 100;
  Gravity = 1066;
var
  Speed, NewSpeed, Left, Dt, DZ: Single;
  Step: TVector3;
begin
  Result := TVector3.Zero;
  { only for PlayerPhysics }
  FKnockReplace := False;
  if not FKnockAir then
    FKnockVel.Z := 0;
  Speed := FKnockVel.Length;
  if (not FKnockAir and (Speed < 0.5)) or (SecondsPassed <= 0) then
  begin
    if not FKnockAir then
      FKnockVel := TVector3.Zero;
  FKnockTime := 0;
    Exit;
  end;
  { idPhysics_Player::Friction, in Doom 3's 60 Hz steps (a long frame
    would stop it at once, or overshoot); in the air no friction, gravity
    (idPhysics_Player::AirMove) until it is back down where it started }
  Left := SecondsPassed;
  while (Left > 0) and (FKnockAir or not FKnockVel.IsZero) do
  begin
    Dt := Min(Left, 1 / 60);
    Left := Left - Dt;
    if FKnockAir then
    begin
      DZ := FKnockVel.Z * Dt - 0.5 * Gravity * Sqr(Dt);
      FKnockVel.Z := FKnockVel.Z - Gravity * Dt;
      if FKnockRise + DZ <= 0 then
      begin
        { landed: the rest of the frame on the ground }
        DZ := -FKnockRise;
        FKnockRise := 0;
        FKnockVel.Z := 0;
        FKnockAir := False;
        WritelnLog('Doom3World', 'Knockback: thrown up %.1f units', [FKnockPeak]);
      end else
      begin
        FKnockRise := FKnockRise + DZ;
        FKnockPeak := Max(FKnockPeak, FKnockRise);
      end;
      Step := Vector3(FKnockVel.X * Dt, FKnockVel.Y * Dt, DZ);
      Result := Result + D3ToCge(Step);
      Continue;
    end;
    Result := Result + D3ToCge(FKnockVel * Dt);
    if FKnockTime > 0 then
    begin
      { idPhysics_Player::Friction: none while knocked back }
      FKnockTime := FKnockTime - Dt;
      Continue;
    end;
    Speed := FKnockVel.Length;
    NewSpeed := Max(0, Speed - Max(Speed, StopSpeed) * Friction * Dt);
    if NewSpeed < 0.5 then
      FKnockVel := TVector3.Zero
    else
      FKnockVel := FKnockVel * (NewSpeed / Speed);
  end;
end;

procedure TD3Game.KnockbackBlocked;
begin
  if not FKnockAir then
    Exit;
  if FKnockVel.Z > 0 then
    { a ceiling: down from here (the view's gravity once it lands) }
    FKnockVel.Z := 0
  else
  begin
    FKnockAir := False;
    FKnockRise := 0;
    FKnockVel.Z := 0;
    WritelnLog('Doom3World', 'Knockback: thrown up %.1f units, landed on something', [FKnockPeak]);
  end;
end;

function TD3Game.StaminaDisabled: Boolean;
begin
  Result := FNoStamina or (StaminaMax <= 0);
end;

function TD3Game.StaminaPercent: Integer;
begin
  if StaminaDisabled then
    Result := -1
  else
    Result := Round(100 * FStamina / StaminaMax);
end;

function TD3Game.RunMultiplier: Single;
const
  { pm_walkspeed, pm_runspeed }
  WalkSpeed = 140;
  RunSpeed = 220;
begin
  Result := (WalkSpeed * (1 - FRunFraction) + RunSpeed * FRunFraction) / WalkSpeed;
end;

procedure TD3Game.UpdateStamina(const SecondsPassed: Single);
var
  Rate: Single;
begin
  { idPlayer::AdjustSpeed }
  if PlayerDead or PlayerFlying then
  begin
    FRunFraction := 1;
    Exit;
  end;
  { holding crouch (upmove < 0) isn't running }
  if PlayerRunning and PlayerMoving and not PlayerCrouchHeld then
  begin
    if not PowerUpActive(PowerupAdrenaline) then
      FStamina := Max(0, FStamina - SecondsPassed);
    if StaminaDisabled or (FStamina > StaminaThreshold) then
      FRunFraction := 1
    else
    if StaminaThreshold <= 0.0001 then
      FRunFraction := 0
    else
      FRunFraction := FStamina / StaminaThreshold;
  end else
  begin
    { 25% faster standing still }
    Rate := StaminaRate;
    if not PlayerMoving then
      Rate := Rate * 1.25;
    { up to pm_stamina: more (adrenaline's 100) is lost once the player
      stops running, as in Doom 3 }
    FStamina := Min(StaminaMax, FStamina + Rate * SecondsPassed);
    FRunFraction := 0;
  end;
end;

function TD3Game.PlayerDead: Boolean;
begin
  Result := Health <= 0;
end;

function TD3Game.ToggleMountedFlashlight: Boolean;
begin
  if FMountedLightOn then
  begin
    FMountedLightOn := False;
    WritelnLog('Doom3World', 'Flashlight off (battery %d%%)', [Round(FlashlightBattery * 100)]);
  end else
  { idPlayer::PerformImpulse IMPULSE_16, FlashlightOn }
  if PlayerDead or FWeaponsDisabled or CinematicActive then
    WritelnLog('Doom3World', 'Flashlight: not now (dead, weapons disabled or a cinematic)')
  else
  if FFlashlightBattery < FlashlightMinActivate * FlashlightDrainTime then
    WritelnLog('Doom3World', 'Flashlight: battery too low (%d%%)', [Round(FlashlightBattery * 100)])
  else
  begin
    FMountedLightOn := True;
    WritelnLog('Doom3World', 'Flashlight on (battery %d%%)', [Round(FlashlightBattery * 100)]);
  end;
  Result := FMountedLightOn;
end;

{ idPlayer::UpdateFlashlight: the battery drains while the light is on (off
  when empty) and charges ten times faster while it is off; with less than
  half the charge time left it flickers (off this frame at 10% chance);
  weapon_flashlight's EnterCinematic / ExitCinematic turn it off and back }
procedure TD3Game.UpdateMountedFlashlight(const SecondsPassed: Single);
var
  Cinematic: Boolean;
begin
  if not FMountedFlashlight then
    Exit;
  Cinematic := CinematicActive;
  if Cinematic <> FMountedInCinematic then
  begin
    FMountedInCinematic := Cinematic;
    if Cinematic then
    begin
      FMountedOnBeforeCinematic := FMountedLightOn;
      FMountedLightOn := False;
    end else
      FMountedLightOn := FMountedOnBeforeCinematic;
  end;
  if PlayerDead then
    FMountedLightOn := False;
  if FMountedLightOn then
  begin
    FFlashlightBattery := FFlashlightBattery - SecondsPassed;
    if FFlashlightBattery < 0 then
    begin
      FFlashlightBattery := 0;
      FMountedLightOn := False;
      WritelnLog('Doom3World', 'Flashlight off: the battery is empty');
    end;
  end else
    FFlashlightBattery := Min(FlashlightDrainTime, FFlashlightBattery +
      SecondsPassed * Max(1, FlashlightDrainTime / FlashlightChargeTime));
  FMountedFlicker := FMountedLightOn and (FFlashlightBattery < FlashlightChargeTime / 2) and
    (Random < FlashlightFlickerChance);
end;

function TD3Game.MountedFlashlightLit: Boolean;
begin
  Result := FMountedLightOn and not FMountedFlicker;
end;

function TD3Game.FlashlightBattery: Single;
begin
  Result := FFlashlightBattery / FlashlightDrainTime;
end;

function TD3Game.FlashlightIntensity: Single;
var
  V: TD3Value;
begin
  Result := 1;
  if (FScript <> nil) and FScript.TryGlobalValue('global_flashlight_intensity', V) and
     (V.Kind = sbFloat) then
    Result := Max(0, V.F);
end;

{$I doom3world_player.inc}
{$I doom3world_entities.inc}
{$I doom3world_d3xp.inc}
{$I doom3world_save.inc}

initialization
  DoorNeedsMove := GetEnvironmentVariable('CD3_DOOR_NEEDS_MOVE') <> '0';
  CinematicScripts := GetEnvironmentVariable('CD3_CINEMATIC_SCRIPTS') <> '0';
  ScriptedMonsterObjects := ['monster_zombie', 'monster_zombie_bernie', 'monster_zombie_security_pistol',
    'monster_demon_imp', 'monster_test',
    { the full game's walking monsters (not in the demo, so not checked
      against their scripts): their projectiles, held missiles, charges
      and melee events are done }
    'monster_demon_hellknight', 'monster_demon_mancubus', 'monster_demon_revenant',
    'monster_demon_maggot', 'monster_demon_pinky', 'monster_demon_trite', 'monster_demon_tick',
    'monster_demon_cherub', 'monster_demon_wraith', 'monster_demon_archvile',
    'monster_zombie_commando_tentacle', 'monster_zombie_commando_cgun',
    'monster_zombie_morgue', 'monster_zombie_sawyer',
    { flying monsters (setMoveType( MOVETYPE_FLY ) in their scripts) and
      bosses, unchecked too }
    'monster_flying_cacodemon', 'monster_flying_lostsoul',
    'monster_boss_cyberdemon', 'monster_boss_guardian', 'monster_boss_guardian_seeker',
    'monster_boss_guardian_spawner',
    'monster_boss_sabaoth', 'monster_boss_vagary',
    { Resurrection of Evil's (d3xp): every event their scripts call is
      handled; the sentry (the player's ally) is left out }
    'monster_demon_vulgar', 'monster_flying_forgotten', 'monster_demon_d3xp_bruiser',
    'monster_turret_ancient', 'monster_hunter_berserk', 'monster_hunter_helltime',
    'monster_hunter_invul', 'monster_boss_maledict'];
end.
