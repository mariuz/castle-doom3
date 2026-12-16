{ Saved games (roadmap "After the playthroughs" 1), the first part: the
  state that survives a level restart.

  A save is text: a line per fact, fields separated by tabs. Loading a
  save loads its map again (entities spawn, the map's script starts from
  main) and RestoreState puts back what is saved: the player (place, yaw,
  health, armor, weapons, clips, ammo, carried items, PDAs, emails, videos,
  objectives, security, stamina, air, powerups), the script's global
  variables, and per entity: lights on or off, brush and model entities
  hidden, monsters' health / death / place, items picked up, triggers
  disabled, doors locked, the smaller entities' state, trigger counts.

  The script goes on where it was: the game's clock is the saved one, the
  threads (stacks, frames, waits) and the actors' script objects are put
  back when the program is the same (the same number of functions and
  global variables), with the actors' states, the doors' and script
  movers' moves, every brush and model entity's place and the delayed
  activations.

  Also: projectiles in flight (made again from their defs), the weapon in
  the hand with its script thread and object, elevators, the lights'
  shader parameters (colors) and fades, which speakers play, god and
  notarget (the view adds noclip). The dead lie where they died: a body
  that was there falls again as a ragdoll at its place.

  Not saved: particles and FX in flight, one-shot sounds, decals. }

const
  SaveMagic = 'castle-doom3-save';
  SaveVersion = 3;

function SaveRot(const V: TVector4): String;
begin
  Result := FloatToStrF(V.X, ffGeneral, 9, 0, DefaultFormatSettings) + ' ' +
    FloatToStrF(V.Y, ffGeneral, 9, 0, DefaultFormatSettings) + ' ' +
    FloatToStrF(V.Z, ffGeneral, 9, 0, DefaultFormatSettings) + ' ' +
    FloatToStrF(V.W, ffGeneral, 9, 0, DefaultFormatSettings);
end;

function LoadRot(const S: String): TVector4;
var
  Parts: TStringArray;
begin
  Result := Vector4(0, 1, 0, 0);
  Parts := Trim(S).Split([' '], TStringSplitOptions.ExcludeEmpty);
  if Length(Parts) >= 4 then
    Result := Vector4(StrToFloatDef(Parts[0], 0, DefaultFormatSettings), StrToFloatDef(Parts[1], 1, DefaultFormatSettings),
      StrToFloatDef(Parts[2], 0, DefaultFormatSettings), StrToFloatDef(Parts[3], 0, DefaultFormatSettings));
end;

function SaveFloat(const F: Single): String;
begin
  Result := FloatToStrF(F, ffGeneral, 9, 0, DefaultFormatSettings);
end;

function SaveVec(const V: TVector3): String;
begin
  Result := SaveFloat(V.X) + ' ' + SaveFloat(V.Y) + ' ' + SaveFloat(V.Z);
end;

function LoadFloat(const S: String): Single;
begin
  Result := StrToFloatDef(Trim(S), 0, DefaultFormatSettings);
end;

function LoadVec(const S: String): TVector3;
var
  Parts: TStringArray;
begin
  Result := TVector3.Zero;
  Parts := Trim(S).Split([' '], TStringSplitOptions.ExcludeEmpty);
  if Length(Parts) >= 3 then
    Result := Vector3(LoadFloat(Parts[0]), LoadFloat(Parts[1]), LoadFloat(Parts[2]));
end;

{ strings in a save: no tabs or line ends }
function SaveText(const S: String): String;
begin
  Result := StringReplace(S, '\', '\\', [rfReplaceAll]);
  Result := StringReplace(Result, #9, '\t', [rfReplaceAll]);
  Result := StringReplace(Result, #13, '', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '\n', [rfReplaceAll]);
end;

function LoadText(const S: String): String;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '\') and (I < Length(S)) then
    begin
      Inc(I);
      case S[I] of
        't': Result := Result + #9;
        'n': Result := Result + #10;
        else Result := Result + S[I];
      end;
    end else
      Result := Result + S[I];
    Inc(I);
  end;
end;

{ The fighting playthrough ---------------------------------------------------- }

function TD3Game.FightTarget(const Eye: TVector3; const MaxDist: Single; const Ignore: String;
  out Target: TVector3; out TargetName: String; const Hunted: String): Boolean;
var
  Mon: TD3Monster;
  Best, Dist: Single;
  Awake: Boolean;
begin
  Result := False;
  Best := MaxDist;
  Target := TVector3.Zero;
  TargetName := '';
  for Mon in FMonsters do
  begin
    if (Mon.State = msDead) or (Mon.Health <= 0) or (Mon.Model = nil) or Mon.Model.Hidden or
       not Mon.Model.Holder.Exists or Mon.Model.Dormant then
      Continue;
    { nothing hurts it (ignoreDamage: the guardian) }
    if Mon.NoDamage then
      Continue;
    if Mon.Actor <> nil then
      { an AI on a static model has no enemy of its own (the guardian's
        spawner: the thing to shoot while it shows) }
      Awake := Mon.Actor.HasEnemy or (Mon.Model.Instance.Model.Meshes.Count = 0)
    else
      Awake := Mon.State in [msChase, msAttack];
    { the hunt shoots its monster asleep too }
    if not Awake and ((Hunted = '') or not SameText(Hunted, Mon.Model.Entity.Name)) then
      Continue;
    if Mon.Dormant and not SameText(Hunted, Mon.Model.Entity.Name) then
      Continue;
    if Pos(',' + Mon.Model.Entity.Name + ',', ',' + Ignore + ',') > 0 then
      Continue;
    Dist := PointsDistance(Eye, Mon.Center);
    if (Dist < Best) and CanSee(Eye, Mon.Center) then
    begin
      Best := Dist;
      Target := MonsterAimPoint(Mon);
      TargetName := Mon.Model.Entity.Name;
      Result := True;
    end;
  end;
end;

{ A boss fight is on: a monster nothing hurts (ignoreDamage) that is after
  the player, within MaxDist, while its part that can be hurt lives (an AI
  on a static model: hell1's guardian and its spawner, which shows only
  while the guardian makes new seekers). }
function TD3Game.FightBoss(const Eye: TVector3; const MaxDist: Single; out Target: TVector3;
  out TargetName: String): Boolean;
var
  Mon: TD3Monster;
  HasPart: Boolean;
begin
  Result := False;
  Target := TVector3.Zero;
  TargetName := '';
  HasPart := False;
  for Mon in FMonsters do
    if (Mon.State <> msDead) and (Mon.Health > 0) and (Mon.Actor <> nil) and (Mon.Model <> nil) and
       (Mon.Model.Instance.Model.Meshes.Count = 0) then
      HasPart := True;
  if not HasPart then
    Exit;
  for Mon in FMonsters do
    if Mon.NoDamage and (Mon.State <> msDead) and (Mon.Actor <> nil) and Mon.Actor.HasEnemy and
       (Mon.Model <> nil) and not Mon.Model.Hidden and Mon.Model.Holder.Exists and
       (Mon.Model.Instance.Model.Meshes.Count > 0) and (Mon.Actor.MoveType <> MoveTypeFly) and
       (PointsDistance(Eye, Mon.Center) < MaxDist) then
    begin
      Target := Mon.Center;
      TargetName := Mon.Model.Entity.Name;
      Exit(True);
    end;
end;

{ A hurt volume that counts as a hazard: on, or (Dormant) off for now but
  one that kills at once when it comes on (a crusher's volume, enabled by
  its script as it slams down). }
function HurtTriggerCounts(const T: TD3Trigger; const MinDamage: Integer; const Dormant: Boolean): Boolean;
const
  DormantDamage = 100;
begin
  Result := (T.Kind = tkHurt) and not T.NoTouch and (T.Damage >= MinDamage);
  if Result and (T.Disabled or T.WaitingForActivation) then
    Result := Dormant and (T.Damage >= DormantDamage);
end;

function TD3Game.DeadlyHazardAt(const Feet: TVector3; const Margin: Single; out What: String;
  const MinDamage: Integer; const Dormant: Boolean): Boolean;
var
  T: TD3Trigger;
  PlayerBox: TBox3D;
begin
  What := '';
  PlayerBox := Box3D(
    Feet - Vector3(PlayerRadius + Margin, Margin, PlayerRadius + Margin),
    Feet + Vector3(PlayerRadius + Margin, PlayerBodyHeight + Margin, PlayerRadius + Margin));
  for T in FTriggers do
    if HurtTriggerCounts(T, MinDamage, Dormant) and T.Touches(PlayerBox) then
    begin
      What := T.Entity.Name;
      Exit(True);
    end;
  Result := False;
end;

function TD3Game.HazardAt(const Feet: TVector3; const Margin: Single; out What: String;
  const Dormant: Boolean): Boolean;
var
  T: TD3Trigger;
  M: TD3MiscEntity;
  PlayerBox: TBox3D;
  Def: TStringList;
  Center: TVector3;
begin
  What := '';
  PlayerBox := Box3D(
    Feet - Vector3(PlayerRadius + Margin, Margin, PlayerRadius + Margin),
    Feet + Vector3(PlayerRadius + Margin, PlayerBodyHeight + Margin, PlayerRadius + Margin));
  for T in FTriggers do
    if HurtTriggerCounts(T, 1, Dormant) and T.Touches(PlayerBox) then
    begin
      What := T.Entity.Name;
      Exit(True);
    end;
  for M in FMisc do
  begin
    if (M.Kind <> ekBarrel) or M.Dead or (M.Brush = nil) or M.Brush.Hidden then
      Continue;
    if M.SplashRadius <= 0 then
    begin
      Def := Decls.EntityDef(M.Entity.Value('def_splash_damage', 'damage_explosion'));
      M.SplashRadius := 50;
      if Def <> nil then
        M.SplashRadius := StrToFloatDef(Def.Values['radius'], 50, DefaultFormatSettings);
    end;
    if M.Brush.Scene.BoundingBox.IsEmpty then
      Continue;
    Center := M.Brush.Scene.BoundingBox.Center;
    if PointsDistance(Center, Feet + Vector3(0, Min(PlayerBodyHeight / 2, Max(0, Center.Y - Feet.Y)), 0)) <
       M.SplashRadius + Margin then
    begin
      What := M.Entity.Name;
      Exit(True);
    end;
  end;
  Result := False;
end;

function TD3Game.IncomingProjectile(const Eye: TVector3; const MissDist, Within, MaxSpeed: Single;
  out Away: TVector3; out Proj: TObject; out What: String): Boolean;
var
  P: TD3Projectile;
  V, Rel, Closest, Side: TVector3;
  Speed2, T, BestT: Single;
begin
  Result := False;
  Away := TVector3.Zero;
  Proj := nil;
  What := '';
  BestT := Within;
  for P in FProjectiles do
  begin
    if P.FromPlayer or (P.HeldBy <> nil) or (P.HeldByWeapon <> nil) or P.Resting or
       (P = FGrabbedProjectile) then
      Continue;
    V := P.Velocity;
    Speed2 := V.LengthSqr;
    { too slow to matter, or too fast to get out of the way of (bullets) }
    if (Speed2 < 100) or (Speed2 > Sqr(MaxSpeed)) then
      Continue;
    { the time of its closest approach }
    Rel := Eye - P.Position;
    T := TVector3.DotProduct(Rel, V) / Speed2;
    if (T <= 0) or (T > BestT) then
      Continue;
    Closest := P.Position + V * T;
    if PointsDistance(Closest, Eye) > MissDist then
      Continue;
    { out of its path, sideways, away from where it passes }
    Side := Vector3(-V.Z, 0, V.X);
    if Side.Length < 0.01 then
      Continue;
    Side := Side.Normalize;
    if TVector3.DotProduct(Eye - Closest, Side) < 0 then
      Side := -Side;
    BestT := T;
    Away := Side;
    Proj := P;
    What := P.DefName;
    Result := True;
  end;
end;

function TD3Game.FightThreat(const Eye: TVector3; const MaxDist: Single; const Ignore: String;
  out Target: TVector3; out TargetName: String): Boolean;
var
  Mon: TD3Monster;
  Best, Dist: Single;
begin
  Result := False;
  Best := MaxDist;
  Target := TVector3.Zero;
  TargetName := '';
  for Mon in FMonsters do
  begin
    if (Mon.State = msDead) or (Mon.Health <= 0) or (Mon.Model = nil) or Mon.Model.Hidden or
       not Mon.Model.Holder.Exists or Mon.Model.Dormant or Mon.Dormant then
      Continue;
    if Mon.Actor <> nil then
    begin
      if not Mon.Actor.HasEnemy then
        Continue;
    end else
    if not (Mon.State in [msChase, msAttack]) then
      Continue;
    if Pos(',' + Mon.Model.Entity.Name + ',', ',' + Ignore + ',') > 0 then
      Continue;
    Dist := PointsDistance(Eye, Mon.Center);
    if (Dist < Best) and not CanSee(Eye, Mon.Center) then
    begin
      Best := Dist;
      Target := Mon.Center;
      TargetName := Mon.Model.Entity.Name;
      Result := True;
    end;
  end;
end;

function TD3Game.MonsterHuntable(const Mon: TD3Monster): Boolean;
begin
  Result := (Mon.Model <> nil) and (Mon.State <> msDead) and (Mon.Health > 0) and
    not Mon.Model.Hidden and Mon.Model.Holder.Exists;
end;

procedure TD3Game.TrackMonsters(const SecondsPassed: Single);
const
  FloorCheckEvery = 1;
  FloorRayUp = 16;
var
  Mon: TD3Monster;
  P, SpawnPoint, N: TVector3;
  D, Gap: Single;
  Was: Boolean;
begin
  for Mon in FMonsters do
  begin
    if (Mon.Model = nil) or Mon.Model.Hidden or not Mon.Model.Holder.Exists then
      Continue;
    P := Mon.Position;
    if not Mon.Appeared then
    begin
      Mon.Appeared := True;
      Mon.TrackPos := P;
      Mon.FloorGapMin := MaxSingle;
      Mon.FloorGapMax := -MaxSingle;
    end;
    D := PointsDistance(P, Mon.TrackPos);
    { a teleport (idAI's teleport, a script's setOrigin) isn't a walk }
    if D < 100 then
      Mon.Travelled := Mon.Travelled + D;
    Mon.TrackPos := P;
    SpawnPoint := D3ToCge(Mon.Model.Entity.Origin);
    Mon.Farthest := Max(Mon.Farthest, Sqrt(Sqr(P.X - SpawnPoint.X) + Sqr(P.Z - SpawnPoint.Z)));
    if Mon.State = msDead then
      Continue;
    if ((Mon.Actor <> nil) and Mon.Actor.HasEnemy) or (Mon.State in [msChase, msAttack]) then
    begin
      Mon.Woke := True;
      if Mon.Health > 0 then
        Mon.AwakeSeconds := Mon.AwakeSeconds + SecondsPassed;
    end;
    { on its feet: not flying, falling or a ragdoll; flying kinds ("fly_speed":
      lost souls, cacodemons) hover before their script sets MOVETYPE_FLY }
    if (Mon.Health <= 0) or (Mon.Ragdoll <> nil) or Mon.Falling or Mon.Model.Dormant or
       ((Mon.Model.EntityDef <> nil) and (Mon.Model.EntityDef.Values['fly_speed'] <> '')) or
       ((Mon.Actor <> nil) and (Mon.Actor.MoveType in [MoveTypeFly, MoveTypeDead])) then
      Continue;
    Mon.FloorCheckTime := Mon.FloorCheckTime - SecondsPassed;
    if Mon.FloorCheckTime > 0 then
      Continue;
    Mon.FloorCheckTime := FloorCheckEvery;
    { not its own triangles }
    Was := Mon.Model.Holder.Pickable;
    Mon.Model.Holder.Pickable := False;
    try
      if WorldHit(P + Vector3(0, FloorRayUp, 0), Vector3(0, -1, 0), 1024, D, N) then
      begin
        Gap := D - FloorRayUp;
        Mon.FloorGapMin := Min(Mon.FloorGapMin, Gap);
        Mon.FloorGapMax := Max(Mon.FloorGapMax, Gap);
        Inc(Mon.FloorChecks);
      end;
    finally
      Mon.Model.Holder.Pickable := Was;
    end;
  end;
end;

procedure TD3Game.MonsterReport;
const
  { a foot over the floor or in it is a suspect (stairs and slopes give a
    few units) }
  FloorTolerance = 12;
var
  Mon: TD3Monster;
  Total, Appeared, Woke, Dead, Alive, Never, Removed, Floating, Sunk, Still: Integer;
  S, Flags, Gaps: String;
begin
  Total := 0; Appeared := 0; Woke := 0; Dead := 0; Alive := 0; Never := 0;
  Floating := 0; Sunk := 0; Still := 0; Removed := 0;
  for Mon in FMonsters do
  begin
    if Mon.Model = nil then
      Continue;
    Inc(Total);
    if not Mon.Appeared then
    begin
      { the map took it away before it showed (delta4's third hell knight:
        a func_remove at the start): nothing to find }
      if Mon.Removed then
        Inc(Removed)
      else
        Inc(Never);
      Continue;
    end;
    Inc(Appeared);
    if Mon.Woke then
      Inc(Woke);
    if (Mon.State = msDead) or (Mon.Health <= 0) then
      Inc(Dead)
    else
      Inc(Alive);
  end;
  if Removed > 0 then
    S := Format(', %d removed by the map before they showed', [Removed])
  else
    S := '';
  WritelnLog('Monsters', 'Monsters: %d in the map, %d appeared (%d never shown%s), %d woke, %d dead, %d alive',
    [Total, Appeared, Never, S, Woke, Dead, Alive]);
  for Mon in FMonsters do
  begin
    if (Mon.Model = nil) or not Mon.Appeared then
      Continue;
    Flags := '';
    if Mon.FloorChecks > 0 then
    begin
      Gaps := Format('feet over the floor %.1f .. %.1f (%d checks)', [Mon.FloorGapMin, Mon.FloorGapMax, Mon.FloorChecks]);
      if Mon.FloorGapMin > FloorTolerance then
      begin
        Flags := Flags + ' FLOATING';
        Inc(Floating);
      end;
      if Mon.FloorGapMax < -FloorTolerance then
      begin
        Flags := Flags + ' SUNK';
        Inc(Sunk);
      end;
    end else
      Gaps := 'no floor checks';
    { killed as it woke: no time to move }
    if (Mon.AwakeSeconds >= 5) and (Mon.Travelled < 8) and ((Mon.Actor = nil) or (Mon.Actor.MoveType <> MoveTypeStatic)) then
    begin
      Flags := Flags + ' NEVER MOVED';
      Inc(Still);
    end;
    if (Mon.State = msDead) or (Mon.Health <= 0) then
      S := Format('dead (awake %.0f s)', [Mon.AwakeSeconds])
    else
    begin
      S := Format('alive (health %d', [Mon.Health]);
      if Mon.Woke then
        S := S + Format(', awake %.0f s)', [Mon.AwakeSeconds])
      else
        S := S + ', asleep)';
    end;
    WritelnLog('Monsters', '%s (%s): spawn %s, at %s, %s, travelled %.0f, farthest %.0f from its spawn, %s%s',
      [Mon.Model.Entity.Name, Mon.Model.Entity.ClassName_, Mon.Model.Entity.Origin.ToString,
       CgeToD3(Mon.Position).ToString, S, Mon.Travelled, Mon.Farthest, Gaps, Flags]);
  end;
  WritelnLog('Monsters', 'Monster suspects: %d floating, %d sunk, %d never moved after waking',
    [Floating, Sunk, Still]);
  S := '';
  for Mon in FMonsters do
    if (Mon.Model <> nil) and not Mon.Appeared and not Mon.Removed then
      S := S + ' ' + Mon.Model.Entity.Name;
  if S <> '' then
    WritelnLog('Monsters', 'Monsters never shown:%s', [S]);
end;

function TD3Game.BestFightSlot: Integer;
const
  { the strongest first; the rocket launcher, grenades and the BFG hurt
    the player up close, the chainsaw and the fists need to be there }
  Order: array [0..5] of String = ('chaingun', 'plasmagun', 'machinegun', 'shotgun', 'pistol', 'fists');
var
  I, Slot: Integer;
  Def: TStringList;
  AmmoType: String;
begin
  Result := -1;
  for I := 0 to High(Order) do
    for Slot := 0 to High(WeaponDefs) do
      if HasWeapon(Slot) and (Pos(Order[I], LowerCase(WeaponDefs[Slot])) > 0) then
      begin
        Def := Decls.EntityDef(WeaponDefs[Slot]);
        AmmoType := '';
        if Def <> nil then
          AmmoType := Def.Values['ammoType'];
        if (Clip[Slot] > 0) or (AmmoType = '') or
           (HasAmmo(AmmoType, StrToIntDef(Def.Values['ammoRequired'], 1)) <> 0) then
          Exit(Slot);
      end;
  { anything it has }
  for Slot := 0 to High(WeaponDefs) do
    if HasWeapon(Slot) then
      Exit(Slot);
end;

class function TD3Game.SavedMapName(const Text: String): String;
var
  Lines: TStringList;
  Parts: TStringArray;
  I: Integer;
begin
  Result := '';
  Lines := TStringList.Create;
  try
    Lines.Text := Text;
    if (Lines.Count = 0) or (Copy(Lines[0], 1, Length(SaveMagic)) <> SaveMagic) then
      Exit;
    for I := 1 to Min(Lines.Count - 1, 8) do
    begin
      Parts := Lines[I].Split([#9]);
      if (Length(Parts) >= 2) and (Parts[0] = 'map') then
        Exit(Parts[1]);
    end;
  finally
    Lines.Free;
  end;
end;

{ What a script spawned entity is made of (sys.spawn, and again when a
  saved game is loaded): an FX, an md5 model with its AI, an AI on a static
  model, a light, a mover, a beam, a particle emitter, a static model.
  Restoring: no FX is started and nothing is logged as new. }
procedure TD3Game.BuildSpawnedEntity(const Other: TD3MapEntity; const Restoring: Boolean);
var
  ME: TD3ModelEntity;
begin
  if SameText(Other.ClassName_, 'func_fx') then
  begin
    { idEntityFx with "start": it plays where the script puts it }
    if (not Restoring) and Other.BoolValue('start') and (Other.Value('fx') <> '') then
    begin
      SetLength(FSpawnedFx, Length(FSpawnedFx) + 1);
      FSpawnedFx[High(FSpawnedFx)] := Other;
    end;
  end else
  begin
    { its entityDef's keys and md5 model; a monster gets its AI
      (idAI's spawn), the script places it afterwards }
    ME := FMap.SpawnModelEntity(Other);
    { an idAI with a static model (the guardian's spawner) }
    if (ME = nil) and (Other.Value('spawnclass') = 'idAI') then
      ME := FMap.SpawnStaticAiEntity(Other);
    if (ME <> nil) and (Other.Value('spawnclass') = 'idAI') then
    begin
      if D3IsMonster(Other) then
        SpawnMonster(ME);
      SpawnAttachments(ME);
      if SpawnActor(ME) <> nil then
        WritelnLog('Doom3World', 'Script spawned %s (%s) with its AI', [Other.Name, Other.ClassName_])
      else
        WritelnLog('Doom3World', 'Script spawned %s (%s)', [Other.Name, Other.ClassName_]);
    end else
    if (ME = nil) and (SameText(Other.ClassName_, 'light') or (Other.Value('spawnclass') = 'idLight')) then
      SpawnScriptLight(Other)
    else
    if (ME = nil) and (SameText(Other.ClassName_, 'func_mover') or (Other.Value('spawnclass') = 'idMover')) then
    begin
      { idMover: the script gives it a model (setModel) and moves it;
        or it has a static model (func_mover_amodel: the guardian's
        spawner's lightning) }
      if FMap.SpawnStaticModelEntity(Other) = nil then
        FMap.SpawnBrushEntity(Other);
      Inc(FSpawnedMovers);
      if FSpawnedMovers = 1 then
        WritelnLog('Doom3World', 'Script spawned the mover %s (%s)', [Other.Name, Other.ClassName_]);
    end else
    if (ME = nil) and (SameText(Other.ClassName_, 'func_beam') or (Other.Value('spawnclass') = 'idBeam')) then
    begin
      { idBeam: from where the script puts it to its target }
      FMap.SpawnBeam(Other);
      Inc(FSpawnedStatics);
      if FSpawnedStatics = 1 then
        WritelnLog('Doom3World', 'Script spawned the beam %s (target "%s")', [Other.Name, Other.Value('target')]);
    end else
    if (ME = nil) and SameText(ExtractFileExt(Other.Value('model')), '.prt') then
    begin
      { a particle emitter (wraith_spawneffect): the script places
        it, shows it and sets its time offset }
      if SpawnEmitterEntity(Other, Other.Value('model')) <> nil then
      begin
        Inc(FSpawnedEmitters);
        if FSpawnedEmitters = 1 then
          WritelnLog('Doom3World', 'Script spawned the emitter %s (%s, %s)',
            [Other.Name, Other.ClassName_, Other.Value('model')]);
      end;
    end else
    if (ME = nil) and (FMap.SpawnStaticModelEntity(Other) <> nil) then
    begin
      { a static model (a func_static's .lwo: the guardian's
        seekers' light beams) }
      Inc(FSpawnedStatics);
      if FSpawnedStatics = 1 then
        WritelnLog('Doom3World', 'Script spawned the static model %s (%s, %s)',
          [Other.Name, Other.ClassName_, Other.Value('model')]);
    end else
    { a target_null is only a place and a name (idTarget) }
    if (Other.Value('spawnclass') <> 'idProjectile') and (Other.Value('spawnclass') <> 'idTarget') and
       not SameText(Other.ClassName_, 'target_null') then
      Unsupported('sys.spawn of ' + Other.ClassName_ + ' (the entity exists for scripts; no light or behavior is made)');
  end;
end;

{ The entity a transform belongs to ('' when none): a brush entity's
  scene, a model entity's holder, a script light. }
function TD3Game.NameOfTransform(const T: TCastleTransform): String;
var
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  SL: TD3ScriptLight;
begin
  Result := '';
  if T = nil then
    Exit;
  for B in FMap.Brushes do
    if B.Scene = T then
      Exit(B.Entity.Name);
  for ME in FMap.Models do
    if ME.Holder = T then
      Exit(ME.Entity.Name);
  for SL in FScriptLights do
    if SL.Light = T then
      Exit(SL.Entity.Name);
end;

function TD3Game.SaveState(const AMapName: String): String;
var
  Bnd: TD3Binding;
  SL: TD3ScriptLight;
  SpawnedLine: array of String;
  L: TStringList;
  I, Slot: Integer;
  D: TVector3;
  Yaw: Single;
  Pair: specialize TPair<String, Integer>;
  RelayPair: specialize TPair<String, Single>;
  V: TD3Value;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  Mon: TD3Monster;
  Item: TD3Item;
  T: TD3Trigger;
  Mov: TD3Mover;
  M: TD3MiscEntity;
  S: String;
  A: TD3Actor;
  C: Integer;
  SM: TD3ScriptMover;
  HandlePair: specialize TPair<Integer, TD3ScriptMover>;
  E: TD3MapEntity;
  Proj: TD3Projectile;
  El: TD3Elevator;
  Sp: TD3Speaker;
  Info: TD3LightInfo;
  SpawnParms: TD3EntityParms;

  procedure Add(const Fields: array of String);
  var
    K: Integer;
    Line: String;
  begin
    Line := '';
    for K := 0 to High(Fields) do
    begin
      if K > 0 then
        Line := Line + #9;
      Line := Line + Fields[K];
    end;
    L.Add(Line);
  end;

begin
  L := TStringList.Create;
  try
    Add([SaveMagic, IntToStr(SaveVersion)]);
    Add(['map', AMapName]);
    Add(['time', SaveFloat(FTime)]);

    { the player }
    D := CgeToD3(PlayerViewDir);
    Yaw := 0;
    if (Abs(D.X) > 0.0001) or (Abs(D.Y) > 0.0001) then
      Yaw := RadToDeg(ArcTan2(D.Y, D.X));
    Add(['player', SaveVec(CgeToD3(PlayerFeet)), SaveFloat(Yaw), IntToStr(Health), IntToStr(Armor)]);
    Slot := FIdealSlot;
    if (Slot < 0) and (FWeapon <> nil) then
      Slot := FWeapon.Slot;
    Add(['weapons', IntToStr(Int64(WeaponBits)), IntToStr(Slot)]);
    for I := 0 to High(Clip) do
      if WeaponDefs[I] <> '' then
        Add(['clip', WeaponDefs[I], IntToStr(Clip[I])]);
    for Pair in FAmmo do
      Add(['ammo', Pair.Key, IntToStr(Pair.Value)]);
    for I := 0 to FCarried.Count - 1 do
      Add(['carried', SaveText(FCarried[I])]);
    for I := 0 to FPdas.Count - 1 do
      Add(['pda', SaveText(FPdas[I])]);
    for I := 0 to FEmails.Count - 1 do
      Add(['email', SaveText(FEmails[I])]);
    for I := 0 to FVideos.Count - 1 do
      Add(['video', SaveText(FVideos[I])]);
    for I := 0 to High(FObjectives) do
      Add(['objective', SaveText(FObjectives[I].Title), SaveText(FObjectives[I].Text),
        SaveText(FObjectives[I].Screenshot), IntToStr(Ord(FObjectives[I].Complete))]);
    Add(['mission', SaveText(FMissionObjective)]);
    Add(['security', SaveText(FSecurity)]);
    Add(['stamina', SaveFloat(FStamina), IntToStr(Ord(FNoStamina)), SaveFloat(FAirTics)]);
    if FMountedFlashlight then
      Add(['flashlight', IntToStr(Ord(FMountedLightOn)), SaveFloat(FFlashlightBattery),
        IntToStr(Ord(FMountedOnBeforeCinematic))]);
    for I := 0 to High(FPowerupEnd) do
      if FPowerupEnd[I] > FTime then
        Add(['powerup', IntToStr(I), SaveFloat(FPowerupEnd[I] - FTime)]);

    { the script's global variables }
    if FScript <> nil then
    begin
      Add(['globals', IntToStr(FScript.GlobalCount)]);
      for I := 0 to FScript.GlobalCount - 1 do
      begin
        V := FScript.GlobalAt(I);
        case V.Kind of
          sbFloat: if V.F <> 0 then Add(['g', IntToStr(I), 'f', SaveFloat(V.F)]);
          sbVector: if not V.V.IsZero then Add(['g', IntToStr(I), 'v', SaveVec(V.V)]);
          sbString: if V.S <> '' then Add(['g', IntToStr(I), 's', SaveText(V.S)]);
          sbEntity: if V.E <> 0 then Add(['g', IntToStr(I), 'e', IntToStr(V.E)]);
        end;
      end;
    end;
    for Pair in FCounts do
      Add(['count', SaveText(Pair.Key), IntToStr(Pair.Value)]);
    for RelayPair in FRelayNext do
      Add(['relay', SaveText(RelayPair.Key), SaveFloat(RelayPair.Value)]);

    { what scripts spawned (sys.spawn), in the order they did (their
      handles are their numbers in the map's entities): made again before
      anything else refers to them. Fields: the handle, removed or not,
      then the keys and values. }
    for E in FScriptSpawned do
    begin
      SetLength(SpawnedLine, 3 + E.Pairs.Count * 2);
      SpawnedLine[0] := 'spawned';
      SpawnedLine[1] := IntToStr(EntityHandle(E));
      SpawnedLine[2] := IntToStr(Ord(FRemovedSpawned.IndexOf(LowerCase(E.Name)) >= 0));
      for I := 0 to E.Pairs.Count - 1 do
      begin
        SpawnedLine[3 + I * 2] := SaveText(E.Pairs.Names[I]);
        SpawnedLine[4 + I * 2] := SaveText(E.Pairs.ValueFromIndex[I]);
      end;
      Add(SpawnedLine);
    end;

    { the script's threads (the weapon's is made again when it is raised)
      and the actors' objects and states }
    if FScript <> nil then
    begin
      Add(['program', IntToStr(FScript.FunctionCount), IntToStr(FScript.GlobalCount)]);
      FScript.SaveThreads(L, '');
      { the weapon in the hand: its script object and state }
      if (FWeapon <> nil) and (FWeapon.Slot = Slot) then
      begin
        Add(['wstate', FWeapon.DefName, SaveText(FWeapon.StateName), SaveText(FWeapon.IdealName),
          IntToStr(Ord(FWeapon.HasIdeal)), IntToStr(Ord(FWeapon.Status)), SaveFloat(FWeapon.AnimDoneTime)]);
        if FWeapon.Obj <> nil then
        begin
          Add(['wobj', FWeapon.DefName, IntToStr(Length(FWeapon.Obj.Fields))]);
          for I := 0 to High(FWeapon.Obj.Fields) do
            Add(['wv', TD3ScriptVM.ValueKind(FWeapon.Obj.Fields[I]), TD3ScriptVM.ValueText(FWeapon.Obj.Fields[I])]);
        end;
      end;
      for A in FActors do
      begin
        Add(['actor', A.Model.Entity.Name, SaveText(A.StateName), SaveText(A.IdealName), IntToStr(Ord(A.HasIdeal)),
          SaveText(A.WaitAction), IntToStr(Ord(A.Thinking)), IntToStr(Ord(A.HasEnemy)), IntToStr(Ord(A.ChaseEnemy)),
          IntToStr(A.TalkState), IntToStr(A.TalkTarget), IntToStr(A.FocusTarget), IntToStr(Ord(A.Moving)),
          SaveVec(A.Goal), SaveFloat(A.Yaw), SaveFloat(A.IdealYaw), IntToStr(A.MoveType), SaveVec(A.Velocity),
          IntToStr(Ord(A.MoveDirect)), IntToStr(Ord(A.WaitMove)), SaveText(A.Attack)]);
        for C := Low(A.Channels) to High(A.Channels) do
          Add(['achan', A.Model.Entity.Name, IntToStr(C), SaveText(A.Channels[C].StateName),
            SaveText(A.Channels[C].PendingName), IntToStr(Ord(A.Channels[C].HasPending)),
            SaveText(A.Channels[C].AnimName), SaveFloat(A.Channels[C].AnimStart),
            SaveFloat(A.Channels[C].AnimLength), IntToStr(Ord(A.Channels[C].AnimLoop))]);
        if A.Obj <> nil then
        begin
          Add(['obj', A.Model.Entity.Name, IntToStr(Length(A.Obj.Fields))]);
          for I := 0 to High(A.Obj.Fields) do
            Add(['ov', TD3ScriptVM.ValueKind(A.Obj.Fields[I]), TD3ScriptVM.ValueText(A.Obj.Fields[I])]);
        end;
      end;
    end;
    for I := 0 to FPending.Count - 1 do
      if FPending[I].Entity <> nil then
        Add(['pending', FPending[I].Entity.Name, SaveFloat(FPending[I].Time)]);

    { where things are }
    for B in FMap.Brushes do
      Add(['xb', B.Entity.Name, SaveVec(B.Scene.Translation), SaveRot(B.Scene.Rotation)]);
    { shader parameters changed since the spawn (a door's lock lamps, a
      script's setShaderParm, setColor) }
    for B in FMap.Brushes do
      if B.Parms <> nil then
      begin
        SpawnParms := TD3EntityParms.Create;
        try
          SpawnParms.FromKeys(B.Entity.Pairs);
          for C := 0 to 11 do
            { a lamp's color is its light's (UpdateLightModel) }
            if ((C > 2) or (FMap.FindLight(B.Entity.Name) < 0)) and
               (Abs(SpawnParms.Parms[C] - B.Parms.Parms[C]) > 0.0001) then
              Add(['parm', B.Entity.Name, IntToStr(C), SaveFloat(B.Parms.Parms[C])]);
        finally
          SpawnParms.Free;
        end;
      end;
    for ME in FMap.Models do
      Add(['xm', ME.Entity.Name, SaveVec(ME.Holder.Translation), SaveRot(ME.Holder.Rotation)]);
    { the script lights: on, color, fade, where (they are no brush or
      model entities) }
    for SL in FScriptLights do
      Add(['slight', SL.Entity.Name, IntToStr(Ord(SL.On)), SaveVec(SL.Color), SaveFloat(SL.Fade),
        SaveVec(SL.Light.Translation)]);
    { what is bound to what (the map's "bind" keys and the scripts' bind /
      bindToJoint), after the places: a binding is made from where the two
      are }
    for Bnd in FBindings do
      if (NameOfTransform(Bnd.Child) <> '') and (NameOfTransform(Bnd.Parent) <> '') then
        Add(['sbind', NameOfTransform(Bnd.Child), NameOfTransform(Bnd.Parent), SaveText(Bnd.Joint),
          IntToStr(Ord(Bnd.Oriented))]);
    { the trigger volumes that ride with a master, or were unbound from
      the map's one: the master and the volume where it is now (after the
      places, like the bindings) }
    for T in FTriggers do
      if (T.Master <> nil) or (T.Entity.Value('bind') <> '') then
        Add(['tbind', T.Entity.Name, NameOfTransform(T.Master), SaveVec(T.Box.Data[0]), SaveVec(T.Box.Data[1]),
          SaveText(T.Joint), IntToStr(Ord(T.Oriented))]);
    for Mov in FMovers do
      Add(['door', Mov.Brush.Entity.Name, IntToStr(Ord(Mov.State)), SaveFloat(Mov.Progress), SaveFloat(Mov.Timer),
        IntToStr(Ord(Mov.Running)), SaveFloat(Mov.Angle), SaveFloat(Mov.Time),
        SaveFloat(Mov.ActivateAt)]);
    for HandlePair in FScriptMovers do
    begin
      SM := HandlePair.Value;
      E := HandleEntity(HandlePair.Key);
      if E = nil then
        Continue;
      Add(['smover', E.Name, SaveVec(SM.Origin), SaveVec(SM.Angles),
        SaveFloat(SM.MoveTime), SaveFloat(SM.MoveSpeed), SaveFloat(SM.AccelTime), SaveFloat(SM.DecelTime),
        IntToStr(Ord(SM.Moving)), SaveVec(SM.MoveFrom), SaveVec(SM.MoveTo), SaveFloat(SM.MoveStart),
        SaveFloat(SM.MoveDuration), IntToStr(Ord(SM.Rotating)), IntToStr(Ord(SM.RotContinuous)),
        SaveVec(SM.RotFrom), SaveVec(SM.RotTo), SaveVec(SM.RotSpeed), SaveFloat(SM.RotStart),
        SaveFloat(SM.RotDuration), IntToStr(Ord(SM.Swaying)), SaveVec(SM.SwayBase), SaveVec(SM.SwayAmplitude),
        SaveFloat(SM.SwayStart), SaveFloat(SM.SwayQuarter)]);
    end;

    { lights riding a master: its matrix when the light was where the map
      puts it (lights' places aren't saved) }
    for I := 0 to High(FLightBindings) do
    begin
      S := '';
      for C := 0 to 15 do
        S := S + ' ' + SaveFloat(FLightBindings[I].MasterStart.Data[C div 4, C mod 4]);
      Add(['lbind', FMap.Light(FLightBindings[I].Light).Entity.Name, FLightBindings[I].MasterName,
        SaveText(FLightBindings[I].Joint), IntToStr(Ord(FLightBindings[I].Oriented)), Trim(S)]);
    end;
    for I := 0 to High(FClaws) do
      Add(['claw', FClaws[I].Model.Entity.Name, SaveFloat(FClaws[I].Angle), SaveFloat(FClaws[I].Target)]);
    Add(['cheats', IntToStr(Ord(God)), IntToStr(Ord(NoTarget))]);
    if FBloomEnabled or (FBloomIntensity <> -0.01) or (FBloomSpeed <> 1) then
      Add(['bloom', IntToStr(Ord(FBloomEnabled)), SaveFloat(FBloomSpeed), SaveFloat(FBloomIntensity)]);
    Add(['sglobals', SaveFloat(D3ShaderGlobals[0]), SaveFloat(D3ShaderGlobals[1]),
      SaveFloat(D3ShaderGlobals[2]), SaveFloat(D3ShaderGlobals[3]), SaveFloat(D3ShaderGlobals[4]),
      SaveFloat(D3ShaderGlobals[5]), SaveFloat(D3ShaderGlobals[6]), SaveFloat(D3ShaderGlobals[7])]);
    if FPortalSky <> nil then
      Add(['portalsky', FPortalSky.Name]);
    for Proj in FProjectiles do
      if (Proj.HeldBy = nil) and (Proj.HeldByWeapon = nil) and (Proj.DefName <> '') then
        Add(['projectile', Proj.DefName, SaveText(Proj.Owner), SaveVec(Proj.Position), SaveVec(Proj.Velocity),
          SaveFloat(Proj.Fuse), IntToStr(Ord(Proj.Resting)), SaveFloat(Proj.Pitch), SaveFloat(Proj.Yaw)]);
    for El in FElevators do
      Add(['elevator', El.Entity.Name, IntToStr(Ord(El.State)), IntToStr(El.CurrentFloor), IntToStr(El.PendingFloor),
        IntToStr(El.LastFloor), IntToStr(Ord(El.ControlsDisabled)), SaveFloat(El.RetryAt), SaveFloat(El.ArriveAt),
        SaveFloat(El.ReturnAt), SaveFloat(El.LastTouch), IntToStr(El.RetryFloor)]);
    for Sp in FSpeakers do
      if Sp.Looping then
        Add(['speaker', Sp.Entity.Name, IntToStr(Ord(Sp.On))]);

    { entities }
    for I := 0 to FMap.LightCount - 1 do
      if FMap.Light(I).Entity <> nil then
      begin
        Info := FMap.Light(I);
        Add(['light', Info.Entity.Name, IntToStr(Ord(Info.StartOn)), IntToStr(Info.Level)]);
        S := '';
        for C := 0 to High(Info.Parms.Parms) do
          S := S + SaveFloat(Info.Parms.Parms[C]) + ' ';
        Add(['lightparms', Info.Entity.Name, Trim(S), SaveFloat(Info.Fade)]);
      end;
    for B in FMap.Brushes do
      if B.Hidden then
        Add(['hidden', B.Entity.Name]);
    for ME in FMap.Models do
      if ME.Hidden then
        Add(['hidden', ME.Entity.Name]);
    { dormancy (idEntity's fl.hasAwakened, dormantStart): awake once, when
      it was cut off from the player's areas }
    for ME in FMap.Models do
      if ME.ClosedOffSpawned or ME.Awakened then
        Add(['dormancy', ME.Entity.Name, IntToStr(Ord(ME.Awakened)), IntToStr(Ord(ME.ClosedOff)),
          SaveFloat(ME.ClosedOffStart), SaveFloat(ME.LastInPvs)]);
    { fx entities that removed themselves (idEntityFx::Event_ClearFx) }
    for I := 0 to FFxGone.Count - 1 do
      Add(['fxgone', FFxGone[I]]);
    { broken lights (idLight::BecomeBroken; their parms are in "lightparms") }
    for I := 0 to FBrokenLights.Count - 1 do
      Add(['lbroken', FBrokenLights[I]]);
    for Mon in FMonsters do
      if Mon.Model <> nil then
        Add(['monster', Mon.Model.Entity.Name, IntToStr(Mon.Health), IntToStr(Ord(Mon.State = msDead)),
          SaveVec(CgeToD3(Mon.Model.Holder.Translation)), SaveFloat(Mon.Yaw), IntToStr(Ord(Mon.Dormant)),
          IntToStr(Ord(Mon.State)), IntToStr(Ord(Mon.Gibbed)), IntToStr(Ord(Mon.NoDamage)),
          IntToStr(IfThen(Mon.HasDamageCap, Mon.DamageCap, -1))]);
    { the monster review's numbers (TrackMonsters) go on after a load }
    for Mon in FMonsters do
      if (Mon.Model <> nil) and Mon.Appeared then
        Add(['mreview', Mon.Model.Entity.Name, IntToStr(Ord(Mon.Woke)), SaveFloat(Mon.Travelled),
          SaveFloat(Mon.Farthest), SaveFloat(Mon.AwakeSeconds), SaveFloat(IfThen(Mon.FloorChecks > 0, Mon.FloorGapMin, 0)),
          SaveFloat(IfThen(Mon.FloorChecks > 0, Mon.FloorGapMax, 0)), IntToStr(Mon.FloorChecks)]);
    for Item in FItems do
      if Item.PickedUp then
        Add(['picked', Item.Entity.Name]);
    for T in FTriggers do
      { also an armed "triggerFirst" one: the map loaded again has it
        waiting for its activation }
      if T.Disabled or T.WaitingForActivation or T.Entity.BoolValue('triggerFirst') then
        Add(['trigger', T.Entity.Name, IntToStr(Ord(T.Disabled)), IntToStr(Ord(T.WaitingForActivation))]);
    for Mov in FMovers do
      Add(['mover', Mov.Brush.Entity.Name, IntToStr(Ord(Mov.Locked)), IntToStr(Ord(Mov.Disabled))]);
    for M in FMisc do
      Add(['misc', M.Entity.Name, IntToStr(Ord(M.Dead)), IntToStr(M.Health), IntToStr(Ord(M.On)),
        IntToStr(M.Count), IntToStr(Ord(M.Disabled))]);
    S := L.Text;
  finally
    L.Free;
  end;
  Result := S;
end;

function TD3Game.RestoreState(const Text: String): Boolean;
var
  L: TStringList;
  P: TStringArray;
  LineIndex, I, N, Slot, GlobalCount: Integer;
  V: TD3Value;
  E: TD3MapEntity;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  Mon: TD3Monster;
  Item: TD3Item;
  T: TD3Trigger;
  Mov: TD3Mover;
  M: TD3MiscEntity;
  Name, Kind: String;
  GlobalsMatch, ObjectivesCleared, ProgramMatch, ThreadsBegun: Boolean;
  A, ObjActor: TD3Actor;
  C, ObjIndex: Integer;
  SM: TD3ScriptMover;
  Pending: TD3PendingTargets;
  Proj: TD3Projectile;
  El: TD3Elevator;
  Sp: TD3Speaker;
  Info: TD3LightInfo;
  Parts: TStringArray;
  M4: TMatrix4;
  WeaponObj: Boolean;
  SL: TD3ScriptLight;

  function Field(const Index: Integer): String;
  begin
    if Index < Length(P) then
      Result := P[Index]
    else
      Result := '';
  end;

  function FieldInt(const Index: Integer): Integer;
  begin
    Result := StrToIntDef(Field(Index), 0);
  end;

begin
  Result := False;
  { a saved game's moveables are where it left them }
  for I := 0 to FMoveables.Count - 1 do
    FMoveables[I].DropPending := False;
  L := TStringList.Create;
  try
    L.Text := Text;
    if L.Count = 0 then
      Exit;
    P := L[0].Split([#9]);
    if (Field(0) <> SaveMagic) or (FieldInt(1) <> SaveVersion) then
    begin
      WritelnWarning('Doom3World', 'Not a saved game of this version');
      Exit;
    end;
    { what the fresh spawn gave is replaced }
    FAmmo.Clear;
    FCarried.Clear;
    FPdas.Clear;
    FEmails.Clear;
    FVideos.Clear;
    ObjectivesCleared := False;
    ProgramMatch := False;
    ThreadsBegun := False;
    ObjActor := nil;
    ObjIndex := 0;
    WeaponObj := False;
    GlobalsMatch := False;
    GlobalCount := 0;
    Slot := -1;
    for LineIndex := 1 to L.Count - 1 do
    begin
      P := L[LineIndex].Split([#9]);
      Kind := Field(0);
      Name := Field(1);
      case Kind of
        'time':
          begin
            { the saved clock: the threads' and movers' times are on it }
            FTime := LoadFloat(Field(1));
            if FScript <> nil then
              FScript.SetTime(FTime);
          end;
        'spawned':
          begin
            { an entity a script spawned: in the map's entities again (its
              handle is its number there), and built unless it was removed }
            E := TD3MapEntity.Create;
            I := 3;
            while I + 1 < Length(P) do
            begin
              E.SetValue(LoadText(P[I]), LoadText(P[I + 1]));
              Inc(I, 2);
            end;
            FMap.MapFile.Entities.Add(E);
            FEntities.AddOrSetValue(LowerCase(E.Name), E);
            FHandles.AddOrSetValue(LowerCase(E.Name), FMap.MapFile.Entities.Count);
            if FMap.MapFile.Entities.Count <> FieldInt(1) then
              WritelnWarning('Doom3World', 'Saved game: the spawned entity %s is number %d now, was %d',
                [E.Name, FMap.MapFile.Entities.Count, FieldInt(1)]);
            FScriptSpawned.Add(E);
            if FieldInt(2) <> 0 then
              FRemovedSpawned.Add(LowerCase(E.Name))
            else
              BuildSpawnedEntity(E, True);
          end;
        'slight':
          begin
            SL := ScriptLightOf(Name);
            if SL <> nil then
            begin
              SL.On := FieldInt(2) <> 0;
              SL.Color := LoadVec(Field(3));
              SL.Fade := LoadFloat(Field(4));
              SL.FadeTime := 0;
              SL.Light.Translation := LoadVec(Field(5));
              ApplyScriptLight(SL);
            end;
          end;
        'tbind':
          for T in FTriggers do
            if T.Entity.Name = Name then
            begin
              { the parts moved as the box moved (a turn of the master
                since the bind is lost for them) }
              T.TransformParts(TranslationMatrix(LoadVec(Field(3)) - T.Box.Data[0]), False);
              T.Box := Box3D(LoadVec(Field(3)), LoadVec(Field(4)));
              if Field(2) = '' then
                BindTrigger(T.Entity, nil)
              else
              if TransformOf(Field(2)) <> nil then
                BindTrigger(T.Entity, TransformOf(Field(2)), FMap.FindModelEntity(Field(2)),
                  LoadText(Field(5)), FieldInt(6) <> 0);
            end;
        'sbind':
          begin
            { bound again, from where the two are now (the places are
              restored before) }
            if (TransformOf(Name) <> nil) and (TransformOf(Field(2)) <> nil) then
            begin
              Unbind(TransformOf(Name));
              if (LoadText(Field(3)) <> '') and (FMap.FindModelEntity(Field(2)) <> nil) then
                BindToJoint(TransformOf(Name), FMap.FindModelEntity(Field(2)), LoadText(Field(3)), FieldInt(4) <> 0)
              else
                Bind(TransformOf(Name), TransformOf(Field(2)));
            end;
          end;
        'program':
          begin
            ProgramMatch := (FScript <> nil) and (FScript.FunctionCount = FieldInt(1)) and
              (FScript.GlobalCount = FieldInt(2));
            if not ProgramMatch then
              WritelnWarning('Doom3World', 'The saved game''s script program isn''t this one: its threads aren''t restored');
          end;
        'threadnext', 'thread', 'tf', 'tv':
          if ProgramMatch then
          begin
            if not ThreadsBegun then
            begin
              FScript.BeginRestoreThreads;
              FPending.Clear;
              ThreadsBegun := True;
            end;
            FScript.RestoreThreadLine(P);
          end;
        'actor':
          if ProgramMatch then
            for A in FActors do
              if A.Model.Entity.Name = Name then
              begin
                A.StateName := LoadText(Field(2));
                A.IdealName := LoadText(Field(3));
                A.HasIdeal := FieldInt(4) <> 0;
                A.IdealFunction := nil;
                if A.HasIdeal and (A.Obj <> nil) then
                  A.IdealFunction := A.Obj.Typ.FindMethodToRun(A.IdealName);
                if A.IdealFunction = nil then
                  A.HasIdeal := False;
                A.WaitAction := LoadText(Field(5));
                A.Thinking := FieldInt(6) <> 0;
                A.HasEnemy := FieldInt(7) <> 0;
                A.ChaseEnemy := FieldInt(8) <> 0;
                A.TalkState := FieldInt(9);
                A.TalkTarget := FieldInt(10);
                A.FocusTarget := FieldInt(11);
                A.Moving := FieldInt(12) <> 0;
                A.Goal := LoadVec(Field(13));
                A.Yaw := LoadFloat(Field(14));
                A.IdealYaw := LoadFloat(Field(15));
                A.MoveType := FieldInt(16);
                A.Velocity := LoadVec(Field(17));
                A.MoveDirect := FieldInt(18) <> 0;
                A.WaitMove := FieldInt(19) <> 0;
                A.Attack := LoadText(Field(20));
                Break;
              end;
        'achan':
          if ProgramMatch then
            for A in FActors do
              if A.Model.Entity.Name = Name then
              begin
                C := FieldInt(2);
                if (C >= Low(A.Channels)) and (C <= High(A.Channels)) then
                begin
                  A.Channels[C].StateName := LoadText(Field(3));
                  A.Channels[C].PendingName := LoadText(Field(4));
                  A.Channels[C].HasPending := FieldInt(5) <> 0;
                  A.Channels[C].PendingFunction := nil;
                  if A.Channels[C].HasPending and (A.Obj <> nil) then
                    A.Channels[C].PendingFunction := A.Obj.Typ.FindMethodToRun(A.Channels[C].PendingName);
                  if A.Channels[C].PendingFunction = nil then
                    A.Channels[C].HasPending := False;
                  A.Channels[C].AnimName := LoadText(Field(6));
                  A.Channels[C].AnimStart := LoadFloat(Field(7));
                  A.Channels[C].AnimLength := LoadFloat(Field(8));
                  A.Channels[C].AnimLoop := FieldInt(9) <> 0;
                  { the model shows the animation again (from its start) }
                  if A.Channels[C].AnimName <> '' then
                    A.Model.Instance.PlayAnim(A.Channels[C].AnimName, A.Channels[C].AnimLoop);
                end;
                Break;
              end;
        'obj':
          begin
            ObjActor := nil;
            ObjIndex := 0;
            if ProgramMatch then
              for A in FActors do
                if (A.Model.Entity.Name = Name) and (A.Obj <> nil) and (Length(A.Obj.Fields) = FieldInt(2)) then
                  ObjActor := A;
          end;
        'ov':
          begin
            if (ObjActor <> nil) and (ObjIndex <= High(ObjActor.Obj.Fields)) then
              ObjActor.Obj.Fields[ObjIndex] := TD3ScriptVM.ValueFrom(Field(1), Field(2));
            Inc(ObjIndex);
          end;
        'pending':
          if ProgramMatch then
          begin
            Pending.Entity := FindEntity(Name);
            Pending.Time := LoadFloat(Field(2));
            if Pending.Entity <> nil then
              FPending.Add(Pending);
          end;
        'xb':
          begin
            B := FMap.FindBrush(Name);
            if B <> nil then
            begin
              B.Scene.Translation := LoadVec(Field(2));
              B.Scene.Rotation := LoadRot(Field(3));
            end;
          end;
        'parm':
          SetEntityParm(FindEntity(Name), FieldInt(2), LoadFloat(Field(3)));
        'xm':
          begin
            ME := FMap.FindModelEntity(Name);
            if ME <> nil then
            begin
              ME.Holder.Translation := LoadVec(Field(2));
              ME.Holder.Rotation := LoadRot(Field(3));
            end;
          end;
        'door':
          for Mov in FMovers do
            if Mov.Brush.Entity.Name = Name then
            begin
              Mov.State := TD3DoorState(FieldInt(2));
              Mov.Progress := LoadFloat(Field(3));
              Mov.Timer := LoadFloat(Field(4));
              Mov.Running := FieldInt(5) <> 0;
              Mov.Angle := LoadFloat(Field(6));
              Mov.Time := LoadFloat(Field(7));
              if Field(8) <> '' then
                Mov.ActivateAt := LoadFloat(Field(8));
            end;
        'smover':
          begin
            SM := ScriptMover(EntityHandle(FindEntity(Name)));
            if SM <> nil then
            begin
              SM.Origin := LoadVec(Field(2));
              SM.Angles := LoadVec(Field(3));
              SM.MoveTime := LoadFloat(Field(4));
              SM.MoveSpeed := LoadFloat(Field(5));
              SM.AccelTime := LoadFloat(Field(6));
              SM.DecelTime := LoadFloat(Field(7));
              SM.Moving := FieldInt(8) <> 0;
              SM.MoveFrom := LoadVec(Field(9));
              SM.MoveTo := LoadVec(Field(10));
              SM.MoveStart := LoadFloat(Field(11));
              SM.MoveDuration := LoadFloat(Field(12));
              SM.Rotating := FieldInt(13) <> 0;
              SM.RotContinuous := FieldInt(14) <> 0;
              SM.RotFrom := LoadVec(Field(15));
              SM.RotTo := LoadVec(Field(16));
              SM.RotSpeed := LoadVec(Field(17));
              SM.RotStart := LoadFloat(Field(18));
              SM.RotDuration := LoadFloat(Field(19));
              SM.Swaying := FieldInt(20) <> 0;
              SM.SwayBase := LoadVec(Field(21));
              SM.SwayAmplitude := LoadVec(Field(22));
              SM.SwayStart := LoadFloat(Field(23));
              SM.SwayQuarter := LoadFloat(Field(24));
            end;
          end;
        'player':
          begin
            FTeleportPending := True;
            FTeleportPos := D3ToCge(LoadVec(Field(1)));
            FTeleportYaw := LoadFloat(Field(2));
            Health := FieldInt(3);
            Armor := FieldInt(4);
          end;
        'weapons':
          begin
            WeaponBits := Cardinal(StrToInt64Def(Field(1), 0));
            Slot := FieldInt(2);
            { the saved weapon is in the hand at once: its thread and object
              follow }
            if (Slot >= 0) and HasWeapon(Slot) and ((FWeapon = nil) or (FWeapon.Slot <> Slot)) then
            begin
              if FWeapon <> nil then
              begin
                DropHeldProjectile(FWeapon);
                if (FScript <> nil) and (FWeapon.Thread <> nil) then
                  FScript.FreeThread(FWeapon.Thread);
                FreeAndNil(FWeapon);
              end;
              FIdealSlot := Slot;
              FWeapon := SpawnWeapon(Slot);
            end;
          end;
        'wstate':
          if ProgramMatch and (FWeapon <> nil) and (FWeapon.DefName = Name) then
          begin
            FWeapon.StateName := LoadText(Field(2));
            FWeapon.IdealName := LoadText(Field(3));
            FWeapon.HasIdeal := FieldInt(4) <> 0;
            FWeapon.IdealFunction := nil;
            if FWeapon.HasIdeal and (FWeapon.Obj <> nil) then
              FWeapon.IdealFunction := FWeapon.Obj.Typ.FindMethodToRun(FWeapon.IdealName);
            if FWeapon.IdealFunction = nil then
              FWeapon.HasIdeal := False;
            FWeapon.Status := TD3WeaponStatus(FieldInt(5));
            FWeapon.AnimDoneTime := LoadFloat(Field(6));
          end;
        'wobj':
          begin
            WeaponObj := ProgramMatch and (FWeapon <> nil) and (FWeapon.DefName = Name) and
              (FWeapon.Obj <> nil) and (Length(FWeapon.Obj.Fields) = FieldInt(2));
            ObjIndex := 0;
          end;
        'wv':
          begin
            if WeaponObj and (ObjIndex <= High(FWeapon.Obj.Fields)) then
              FWeapon.Obj.Fields[ObjIndex] := TD3ScriptVM.ValueFrom(Field(1), Field(2));
            Inc(ObjIndex);
          end;
        'cheats':
          begin
            God := FieldInt(1) <> 0;
            NoTarget := FieldInt(2) <> 0;
          end;
        'lbind':
          begin
            Parts := Field(5).Split([' ']);
            if Length(Parts) = 16 then
            begin
              for C := 0 to 15 do
                M4.Data[C div 4, C mod 4] := LoadFloat(Parts[C]);
              AddLightBinding(FMap.FindLight(Name), Field(2), LoadText(Field(3)), FieldInt(4) <> 0, M4, True);
            end;
          end;
        'claw':
          begin
            I := ClawIndex(FMap.FindModelEntity(Name));
            if I >= 0 then
            begin
              SetClawFingers(I, LoadFloat(Field(2)));
              FClaws[I].Target := LoadFloat(Field(3));
            end;
          end;
        'bloom':
          begin
            FBloomEnabled := FieldInt(1) <> 0;
            FBloomSpeed := LoadFloat(Field(2));
            FBloomIntensity := LoadFloat(Field(3));
          end;
        'sglobals':
          for I := 0 to High(D3ShaderGlobals) do
            D3ShaderGlobals[I] := LoadFloat(Field(1 + I));
        'portalsky':
          if FindEntity(Field(1)) <> nil then
            FPortalSky := FindEntity(Field(1));
        'projectile':
          begin
            Proj := SpawnProjectile(Name, LoadText(Field(2)), LoadVec(Field(3)), LoadVec(Field(4)));
            if Proj <> nil then
            begin
              Proj.Position := LoadVec(Field(3));
              Proj.Velocity := LoadVec(Field(4));
              Proj.Fuse := LoadFloat(Field(5));
              Proj.Resting := FieldInt(6) <> 0;
              Proj.Pitch := LoadFloat(Field(7));
              Proj.Yaw := LoadFloat(Field(8));
            end;
          end;
        'elevator':
          for El in FElevators do
            if El.Entity.Name = Name then
            begin
              El.State := TD3ElevatorState(FieldInt(2));
              El.CurrentFloor := FieldInt(3);
              El.PendingFloor := FieldInt(4);
              El.LastFloor := FieldInt(5);
              El.ControlsDisabled := FieldInt(6) <> 0;
              El.RetryAt := LoadFloat(Field(7));
              El.ArriveAt := LoadFloat(Field(8));
              El.ReturnAt := LoadFloat(Field(9));
              El.LastTouch := LoadFloat(Field(10));
              El.RetryFloor := FieldInt(11);
            end;
        'speaker':
          for Sp in FSpeakers do
            if (Sp.Entity.Name = Name) and Sp.Looping then
            begin
              Sp.On := FieldInt(2) <> 0;
              if Sp.On and (Sp.Source.Sound = nil) then
                Sp.Source.Sound := Sp.Sound
              else
              if not Sp.On and (Sp.Source.Sound <> nil) then
                Sp.Source.Sound := nil;
            end;
        'lightparms':
          begin
            I := FMap.FindLight(Name);
            if I >= 0 then
            begin
              Info := FMap.Light(I);
              Parts := Trim(Field(2)).Split([' '], TStringSplitOptions.ExcludeEmpty);
              for C := 0 to Min(High(Parts), High(Info.Parms.Parms)) do
                if Abs(Info.Parms.Parms[C] - LoadFloat(Parts[C])) > 0.0001 then
                  FMap.SetLightParm(I, C, LoadFloat(Parts[C]));
              if Abs(Info.Fade - LoadFloat(Field(3))) > 0.0001 then
                FMap.SetLightFade(I, LoadFloat(Field(3)));
            end;
          end;
        'clip':
          for I := 0 to High(WeaponDefs) do
            if WeaponDefs[I] = Name then
              Clip[I] := FieldInt(2);
        'ammo': FAmmo.AddOrSetValue(Name, FieldInt(2));
        'carried': FCarried.Add(LoadText(Name));
        'pda': FPdas.Add(LoadText(Name));
        'email': FEmails.Add(LoadText(Name));
        'video': FVideos.Add(LoadText(Name));
        'objective':
          begin
            if not ObjectivesCleared then
            begin
              SetLength(FObjectives, 0);
              ObjectivesCleared := True;
            end;
            SetLength(FObjectives, Length(FObjectives) + 1);
            FObjectives[High(FObjectives)].Title := LoadText(Field(1));
            FObjectives[High(FObjectives)].Text := LoadText(Field(2));
            FObjectives[High(FObjectives)].Screenshot := LoadText(Field(3));
            FObjectives[High(FObjectives)].Complete := FieldInt(4) <> 0;
          end;
        'mission': FMissionObjective := LoadText(Name);
        'security': FSecurity := LoadText(Name);
        'stamina':
          begin
            FStamina := LoadFloat(Field(1));
            FNoStamina := FieldInt(2) <> 0;
            FAirTics := LoadFloat(Field(3));
          end;
        'flashlight':
          begin
            FMountedLightOn := FieldInt(1) <> 0;
            FFlashlightBattery := LoadFloat(Field(2));
            FMountedOnBeforeCinematic := FieldInt(3) <> 0;
          end;
        'powerup':
          if (FieldInt(1) >= 0) and (FieldInt(1) <= High(FPowerupEnd)) then
            FPowerupEnd[FieldInt(1)] := FTime + LoadFloat(Field(2));
        'globals':
          begin
            GlobalCount := FieldInt(1);
            { the same program: the same variables at the same places }
            GlobalsMatch := (FScript <> nil) and (FScript.GlobalCount = GlobalCount);
            if not GlobalsMatch then
              WritelnWarning('Doom3World', 'The saved game''s script variables don''t match the program: not restored');
          end;
        'g':
          if GlobalsMatch then
          begin
            N := FieldInt(1);
            V := FScript.GlobalAt(N);
            case Field(2) of
              'f': if V.Kind = sbFloat then V.F := LoadFloat(Field(3));
              'v': if V.Kind = sbVector then V.V := LoadVec(Field(3));
              's': if V.Kind = sbString then V.S := LoadText(Field(3));
              'e': if V.Kind = sbEntity then V.E := FieldInt(3);
            end;
            FScript.SetGlobalAt(N, V);
          end;
        'count': FCounts.AddOrSetValue(LoadText(Name), FieldInt(2));
        'relay': FRelayNext.AddOrSetValue(LoadText(Name), LoadFloat(Field(2)));
        'lbroken':
          if FEntities.TryGetValue(LowerCase(Name), E) then
            BreakLight(E, True);
        'fxgone':
          begin
            FFxGone.Add(LowerCase(Name));
            FRemovedNames.Add(LowerCase(Name));
          end;
        'light':
          begin
            I := FMap.FindLight(Name);
            if (I >= 0) and (FMap.Light(I).StartOn <> (FieldInt(2) <> 0)) then
              FMap.SetLightOn(I, FieldInt(2) <> 0);
            { the level of a dimmed light (saves before it: none) }
            if (I >= 0) and (FieldInt(2) <> 0) and (FieldInt(3) > 0) and (FMap.Light(I).Level <> FieldInt(3)) then
              FMap.SetLightLevel(I, FieldInt(3));
          end;
        'hidden':
          begin
            B := FMap.FindBrush(Name);
            if (B <> nil) and not B.Hidden then
              B.SetHidden(True);
            ME := FMap.FindModelEntity(Name);
            if (ME <> nil) and not ME.Hidden then
            begin
              ME.Hidden := True;
              ME.Holder.Exists := False;
            end;
          end;
        'dormancy':
          begin
            ME := FMap.FindModelEntity(Name);
            if ME <> nil then
            begin
              ME.Awakened := FieldInt(2) <> 0;
              ME.ClosedOff := FieldInt(3) <> 0;
              ME.ClosedOffStart := LoadFloat(Field(4));
              ME.LastInPvs := LoadFloat(Field(5));
              { not its first check (that one thinks) }
              ME.ClosedOffSpawned := True;
              ME.ClosedOffSpawnTime := -1;
            end;
          end;
        'mreview':
          for Mon in FMonsters do
            if (Mon.Model <> nil) and (Mon.Model.Entity.Name = Name) then
            begin
              Mon.Appeared := True;
              Mon.TrackPos := Mon.Position;
              Mon.Woke := FieldInt(2) <> 0;
              Mon.Travelled := LoadFloat(Field(3));
              Mon.Farthest := LoadFloat(Field(4));
              Mon.AwakeSeconds := LoadFloat(Field(5));
              Mon.FloorGapMin := LoadFloat(Field(6));
              Mon.FloorGapMax := LoadFloat(Field(7));
              Mon.FloorChecks := FieldInt(8);
              if Mon.FloorChecks = 0 then
              begin
                Mon.FloorGapMin := MaxSingle;
                Mon.FloorGapMax := -MaxSingle;
              end;
            end;
        'monster':
          for Mon in FMonsters do
            if (Mon.Model <> nil) and (Mon.Model.Entity.Name = Name) then
            begin
              { its script's ignoreDamage (saves before this field: off) }
              Mon.NoDamage := (Length(P) > 9) and (FieldInt(9) <> 0);
              { its setDamageCap (-1: none; saves before this field: none) }
              Mon.HasDamageCap := (Length(P) > 10) and (FieldInt(10) >= 0);
              if Mon.HasDamageCap then
                Mon.DamageCap := FieldInt(10);
              if FieldInt(3) <> 0 then
              begin
                { dead: its body (unless it was gone: hidden above) lies
                  where it died, falling there again as a ragdoll }
                Mon.Model.Holder.Translation := D3ToCge(LoadVec(Field(4)));
                Mon.Yaw := LoadFloat(Field(5));
                Mon.Health := Min(0, FieldInt(2));
                Mon.State := msDead;
                Mon.StateTime := 1000;
                Mon.Dormant := False;
                { gibbed: its body shrivelled away (saves before this field
                  have no gibbed flag) }
                if (Length(P) > 8) and (FieldInt(8) <> 0) then
                begin
                  Mon.Gibbed := True;
                  Mon.GibTime := -1000;
                  Mon.Model.Holder.Exists := False;
                  Break;
                end;
                { hidden at spawn (shown by a trigger) but not in the save:
                  its body is there (else no ragdoll, and it sank away) }
                if Mon.Model.Hidden and (L.IndexOf('hidden'#9 + Name) < 0) then
                begin
                  Mon.Model.Hidden := False;
                  Mon.Model.Holder.Exists := True;
                end;
                if not Mon.Model.Hidden and Mon.Model.Holder.Exists then
                begin
                  if RagdollEnabled then
                    MonsterRagdoll(Mon, TVector3.Zero)
                  else
                    RemoveEntity(Mon.Model.Entity);
                end;
              end else
              begin
                Mon.Health := FieldInt(2);
                Mon.Model.Holder.Translation := D3ToCge(LoadVec(Field(4)));
                Mon.Yaw := LoadFloat(Field(5));
                if Length(P) > 7 then
                begin
                  Mon.Dormant := FieldInt(6) <> 0;
                  Mon.State := TD3MonsterState(FieldInt(7));
                end;
              end;
              Break;
            end;
        'picked':
          for Item in FItems do
            if Item.Entity.Name = Name then
            begin
              Item.PickedUp := True;
              RemoveEntity(Item.Entity);
              Break;
            end;
        'trigger':
          for T in FTriggers do
            if T.Entity.Name = Name then
            begin
              T.Disabled := FieldInt(2) <> 0;
              T.WaitingForActivation := FieldInt(3) <> 0;
            end;
        'mover':
          for Mov in FMovers do
            if Mov.Brush.Entity.Name = Name then
            begin
              Mov.Locked := FieldInt(2) <> 0;
              Mov.Disabled := FieldInt(3) <> 0;
            end;
        'misc':
          for M in FMisc do
            if M.Entity.Name = Name then
            begin
              M.Health := FieldInt(3);
              M.On := FieldInt(4) <> 0;
              M.Count := FieldInt(5);
              { a random earthquake switched off by an activation }
              M.Disabled := FieldInt(6) <> 0;
              if M.Kind = ekTimer then
                M.NextTime := -1;
              if (FieldInt(2) <> 0) and not M.Dead then
              begin
                M.Dead := True;
                if M.Brush <> nil then
                  M.Brush.SetHidden(True);
              end;
            end;
      end;
    end;
    { entities the fresh spawn shows but the save had hidden are handled
      above; the other way (hidden at spawn, shown when saved) }
    for B in FMap.Brushes do
      if B.Hidden and (L.IndexOf('hidden'#9 + B.Entity.Name) < 0) then
      begin
        E := B.Entity;
        { (items and the smaller entities hide theirs themselves) }
        if (MiscOf(E) = nil) and (ItemOf(E) = nil) then
          B.SetHidden(False);
      end;
    { models hidden at spawn that the save had shown (monsters woken by a
      trigger): shown, with their monster }
    for ME in FMap.Models do
      if ME.Hidden and (L.IndexOf('hidden'#9 + ME.Entity.Name) < 0) then
      begin
        N := 0;
        for Mon in FMonsters do
          if Mon.Model = ME then
          begin
            Inc(N);
            if Mon.State = msDead then
              Inc(N);
          end;
        { (dead ones stay gone) }
        if N >= 2 then
          Continue;
        ME.Hidden := False;
        ME.Holder.Exists := True;
        if (N = 0) and (Copy(LowerCase(ME.Entity.ClassName_), 1, 8) = 'monster_') then
          SpawnMonster(ME);
      end;
    { the fresh map script's first moments (a camera, a fade) are undone:
      the saved threads go on instead }
    if ThreadsBegun then
    begin
      FCameraEntity := nil;
      FCameraAnim := nil;
      FFadeTime := 0;
      FFadeTo := TVector4.Zero;
      FFadeFrom := TVector4.Zero;
    end;
    if (Slot >= 0) and HasWeapon(Slot) then
      SelectWeapon(Slot);
    WritelnLog('Doom3World', 'Saved game restored: %d lines, health %d, %d script variables',
      [L.Count, Health, GlobalCount]);
    Result := True;
  finally
    L.Free;
  end;
end;

function TD3Game.PersistentInfo: String;
var
  L: TStringList;
  I: Integer;
  Pair: specialize TPair<String, Integer>;
begin
  L := TStringList.Create;
  try
    L.Add('armor'#9 + IntToStr(Armor));
    for I := 0 to High(WeaponDefs) do
      if (WeaponDefs[I] <> '') and HasWeapon(I) then
        L.Add('weapon'#9 + WeaponDefs[I] + #9 + IntToStr(Clip[I]));
    for Pair in FAmmo do
      L.Add('ammo'#9 + Pair.Key + #9 + IntToStr(Pair.Value));
    Result := L.Text;
  finally
    L.Free;
  end;
end;

procedure TD3Game.RestorePersistentInfo(const Text: String);
var
  L: TStringList;
  F: TStringArray;
  I, J, Weapons: Integer;
begin
  L := TStringList.Create;
  try
    L.Text := Text;
    Weapons := 0;
    for I := 0 to L.Count - 1 do
    begin
      F := L[I].Split([#9]);
      if Length(F) < 2 then
        Continue;
      case F[0] of
        'armor': Armor := Max(Armor, StrToIntDef(F[1], 0));
        'weapon':
          for J := 0 to High(WeaponDefs) do
            if SameText(WeaponDefs[J], F[1]) then
            begin
              if not HasWeapon(J) then
                Inc(Weapons);
              WeaponBits := WeaponBits or (Cardinal(1) shl J);
              if Length(F) > 2 then
                Clip[J] := Max(Clip[J], StrToIntDef(F[2], 0));
            end;
        'ammo':
          if Length(F) > 2 then
            SetAmmo(F[1], Max(AmmoCount(F[1]), StrToIntDef(F[2], 0)));
      end;
    end;
    WritelnLog('Doom3World', 'Inventory from the last map: %d weapons more, armor %d', [Weapons, Armor]);
  finally
    L.Free;
  end;
end;
