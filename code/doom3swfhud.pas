{
  Copyright 2026 Castle Doom 3 developers.

  This program is free software; you can redistribute it and/or modify it
  under the terms of the GNU General Public License as published by the Free
  Software Foundation; either version 2 of the License, or (at your option)
  any later version.

  Doom 3 BFG's HUD: its Flash movie generated/swf/hud.bswf (Doom3Swf)
  driven by the game's state, after idMenuScreen_HUD in the Doom 3 BFG
  source (neo/d3xp/menus/MenuScreen_HUD.cpp: the sprites it looks up by
  name, the frames it stops on, the rollOn / rollOff animations it plays)
  and the idPlayer code that calls it (UpdateHudStats, the pickup list,
  the cursors).
}
unit Doom3SwfHud;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes,
  CastleVectors,
  Doom3Swf, Doom3World;

type
  TD3SwfHud = class
  strict private
    FMovie: TD3Swf;
    FStarted: Boolean;
    FPlayerInfo, FStamina, FTip, FHealthBorder, FHealthPulse, FArmorFrame,
      FOxygen, FFlashlight, FObjective, FObjectiveComplete, FAmmoInfo,
      FWeaponPills, FWeaponImg, FNewWeapon, FPickupInfo,
      FTalkCursor, FCombatCursor, FGrabberCursor: TSwfSpriteInstance;
    FLocationName: TSwfTextInstance;
    FHealth: Integer;
    FSlot: Integer;
    FWeapons: String;
    FTipText, FObjectiveNotice: String;
    FObjectiveComplete_: Boolean;
    FCursor: Integer;
    FTalkName: String;
    FPickups: TStringList;
    FTime: Double;
    FFound: Boolean;
    procedure ToggleNewNotification(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure FindSprites;
    procedure UpdateHealthArmor(const Game: TD3Game);
    procedure UpdateStamina(const Game: TD3Game);
    procedure UpdateWeaponInfo(const Game: TD3Game);
    procedure UpdateWeaponStates(const Game: TD3Game);
    procedure UpdateTipAndObjective(const Game: TD3Game);
    procedure UpdateOxygen(const Game: TD3Game);
    procedure UpdateFlashlight(const Game: TD3Game);
    procedure UpdatePickups;
    procedure UpdateCursor(const Game: TD3Game; const Crosshair: Boolean);
    procedure SetIcons(const Holder: TSwfSpriteInstance; const Prefix: array of String;
      const MaterialName: String);
  public
    constructor Create;
    destructor Destroy; override;
    { generated/swf/hud.bswf; False when the data hasn't it }
    function Load(const Path: String = 'generated/swf/hud.bswf'): Boolean;
    { the game's state into the movie, then Seconds of its frames;
      Location: the player's location name; Crosshair: the weapon shows one }
    procedure Update(const Game: TD3Game; const Seconds: Single;
      const Location: String; const Crosshair: Boolean = True);
    { an item pickup line (idInventory::pickupItemNames: up to 5 shown) }
    procedure Pickup(const Text: String);
    property Movie: TD3Swf read FMovie;
    { the movie's sprites into the log: "[depth] [name/name...]" }
    procedure LogSprites(const Args: String);
  end;

{ a movie's sprites into the log: Args "[depth] [name name...]" }
procedure LogSwfSprites(const Movie: TD3Swf; const Args: String);

implementation

uses
  Math, CastleLog,
  Doom3Decls;

const
  CursorNone = 0;
  CursorTalk = 1;
  CursorCombat = 2;

constructor TD3SwfHud.Create;
begin
  inherited Create;
  FMovie := TD3Swf.Create;
  FPickups := TStringList.Create;
  FSlot := -2;
  FHealth := -1;
  FCursor := -1;
end;

destructor TD3SwfHud.Destroy;
begin
  FreeAndNil(FMovie);
  FreeAndNil(FPickups);
  inherited;
end;

function TD3SwfHud.Load(const Path: String): Boolean;
begin
  Result := FMovie.Load(Path);
  if not Result then
    Exit;
  FMovie.SetNative('toggleNewNotification', @ToggleNewNotification);
  FindSprites;
end;

procedure TD3SwfHud.ToggleNewNotification(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  { idTriggerNewPDAOrVideo: the PDA / video icons (no downloads here) }
end;

procedure TD3SwfHud.FindSprites;
begin
  { idMenuScreen_HUD::ShowScreen }
  FPlayerInfo := FMovie.Nested(['_bottomLeft', 'playerInfo', 'info']);
  FStamina := FMovie.Nested(['_bottomLeft', 'stamina']);
  FLocationName := FMovie.NestedText(['_bottomLeft', 'location', 'txtVal']);
  FTip := FMovie.Nested(['_left', 'tip']);
  if FPlayerInfo <> nil then
  begin
    FHealthBorder := FPlayerInfo.Nested(['healthBorder', 'damage']);
    FHealthPulse := FPlayerInfo.Nested(['healthBorder', 'pulse']);
    FArmorFrame := FPlayerInfo.Nested(['armorFrame']);
  end;
  FOxygen := FMovie.Nested(['_bottomLeft', 'oxygen']);
  FFlashlight := FMovie.Nested(['_bottomLeft', 'flashlight']);
  FObjective := FMovie.Nested(['_right', 'objective']);
  FObjectiveComplete := FMovie.Nested(['_right', 'objectiveComplete']);
  FAmmoInfo := FMovie.Nested(['_bottomRight', 'ammoInfo']);
  FWeaponPills := FMovie.Nested(['_bottomRight', 'weaponState']);
  FWeaponImg := FMovie.Nested(['_bottomRight', 'weaponIcon']);
  FNewWeapon := FMovie.Nested(['_center', 'newWeapon']);
  FPickupInfo := FMovie.Nested(['_bottomLeft', 'pickupInfo']);
  FTalkCursor := FMovie.Nested(['_center', 'crosshairTalk']);
  FCombatCursor := FMovie.Nested(['_center', 'crosshairCombat']);
  FGrabberCursor := FMovie.Nested(['_center', 'crosshairGrabber']);
  if not FFound and ((FPlayerInfo = nil) or (FAmmoInfo = nil) or (FCombatCursor = nil)) then
    WritelnWarning('Doom3SwfHud', 'Flash HUD "%s": sprites missing (player info %s, ammo %s, crosshair %s)',
      [FMovie.Path, BoolToStr(FPlayerInfo <> nil, True), BoolToStr(FAmmoInfo <> nil, True),
       BoolToStr(FCombatCursor <> nil, True)]);
  FFound := True;
end;

procedure TD3SwfHud.LogSprites(const Args: String);
begin
  LogSwfSprites(FMovie, Args);
end;

procedure LogSwfSprites(const Movie: TD3Swf; const Args: String);
var
  Parts, Lines: TStringList;
  Depth: Integer;
  Path: array of String;
  I: Integer;
  Start: TSwfSpriteInstance;
begin
  Parts := TStringList.Create;
  Lines := TStringList.Create;
  try
    Parts.Delimiter := ' ';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText := Args;
    Depth := 3;
    Path := nil;
    for I := 0 to Parts.Count - 1 do
      if Parts[I] = '' then
        Continue
      else
      if StrToIntDef(Parts[I], -1) > 0 then
        Depth := StrToInt(Parts[I])
      else
      begin
        SetLength(Path, Length(Path) + 1);
        Path[High(Path)] := Parts[I];
      end;
    if Length(Path) > 0 then
      Start := Movie.Nested(Path)
    else
      Start := Movie.Root;
    if Start = nil then
    begin
      WritelnLog('Doom3SwfHud', 'Flash movie "%s": no sprite "%s"', [Movie.Path, Args]);
      Exit;
    end;
    Start.Describe(Lines, '  ', Depth);
    WritelnLog('Doom3SwfHud', 'Flash movie "%s" sprites (%s, frame %d of %d):' + LineEnding + '%s',
      [Movie.Path, Args, Start.CurrentFrame, Start.Def.FrameCount, Lines.Text]);
  finally
    Parts.Free;
    Lines.Free;
  end;
end;

procedure TD3SwfHud.UpdateHealthArmor(const Game: TD3Game);
var
  T: TSwfTextInstance;
  Health, GB: Integer;
begin
  if FPlayerInfo = nil then
    Exit;
  Health := Game.Health;
  T := FPlayerInfo.NestedText(['health', 'txtVal']);
  if T <> nil then
  begin
    T.SetText(IntToStr(Health));
    T.SetStrokeInfo(True, 0.75, 1.5);
    if Health > 60 then
      GB := 255
    else
    if Health > 30 then
      GB := 156
    else
      GB := 0;
    T.Color := Vector4(1, GB / 255, GB / 255, 1);
  end;
  T := FPlayerInfo.NestedText(['armor', 'txtVal']);
  if T <> nil then
  begin
    T.SetText(IntToStr(Game.Armor));
    T.SetStrokeInfo(True, 0.75, 1.5);
    if FArmorFrame <> nil then
      if Game.Armor = 0 then
        FArmorFrame.StopFrame(2)
      else
        FArmorFrame.StopFrame(1);
  end;
  if FHealthBorder <> nil then
    FHealthBorder.StopFrame(EnsureRange(100 - Health + 1, 1, 101));
  { idPlayer's healthPulse / healthTake: health given }
  if (FHealthPulse <> nil) and (FHealth >= 0) and (Health > FHealth) then
  begin
    FHealthPulse.SetVisible(True);
    FHealthPulse.PlayFrame('rollOn');
  end;
  FHealth := Health;
end;

procedure TD3SwfHud.UpdateStamina(const Game: TD3Game);
var
  P: Integer;
begin
  if FStamina = nil then
    Exit;
  P := Game.StaminaPercent;
  if P < 0 then
    FStamina.SetVisible(False)
  else
  begin
    FStamina.SetVisible(True);
    FStamina.StopFrame(P + 1);
  end;
end;

procedure TD3SwfHud.UpdateWeaponInfo(const Game: TD3Game);
var
  W: TD3Weapon;
  InClip, Total, LowAmmo: Integer;
  ClipSprite, LowSprite, ClipEmptySprite, AmmoEmptySprite, AmmoSprite: TSwfSpriteInstance;
  TxtClip, TxtAmmo: TSwfTextInstance;
  ClipEmpty, ClipLow: Boolean;
begin
  if FAmmoInfo = nil then
    Exit;
  W := Game.Weapon;
  if (W = nil) or (W.AmmoType = '') then
  begin
    { AmmoAvailable -1: fists, the flashlight... }
    FAmmoInfo.SetVisible(False);
    Exit;
  end;
  Total := Game.AmmoCount(W.AmmoType);
  if W.ClipSize > 0 then
    InClip := Game.Clip[W.Slot]
  else
    InClip := 0;
  LowAmmo := StrToIntDef(W.Def.Values['lowAmmo'], 0);
  FAmmoInfo.SetVisible(True);
  FAmmoInfo.SetYPos(0);
  if W.ClipSize > 0 then
  begin
    FAmmoInfo.StopFrame(1);
    ClipSprite := FAmmoInfo.Nested(['info', 'clip']);
    LowSprite := FAmmoInfo.Nested(['info', 'lowAmmo']);
    ClipEmptySprite := FAmmoInfo.Nested(['info', 'clipEmpty']);
    AmmoEmptySprite := FAmmoInfo.Nested(['info', 'noAmmo']);
    AmmoSprite := FAmmoInfo.Nested(['info', 'ammoCount']);
    TxtClip := FAmmoInfo.NestedText(['info', 'clip', 'clipCount', 'txtVal']);
    TxtAmmo := FAmmoInfo.NestedText(['info', 'ammoCount', 'txtVal']);
    ClipEmpty := InClip = 0;
    ClipLow := InClip <= LowAmmo;
    if (ClipSprite <> nil) and (LowSprite <> nil) and (ClipEmptySprite <> nil) then
    begin
      if ClipEmpty then
      begin
        LowSprite.SetVisible(False);
        ClipEmptySprite.SetVisible(True);
        ClipSprite.StopFrame(3);
      end else
      if ClipLow then
      begin
        LowSprite.SetVisible(True);
        ClipEmptySprite.SetVisible(False);
        ClipSprite.StopFrame(2);
      end else
      begin
        LowSprite.SetVisible(False);
        ClipEmptySprite.SetVisible(False);
        ClipSprite.StopFrame(1);
      end;
      if TxtClip <> nil then
      begin
        TxtClip.SetText(IntToStr(InClip));
        TxtClip.SetStrokeInfo(True, 0.75, 1.5);
      end;
    end;
    if TxtAmmo <> nil then
    begin
      if (AmmoEmptySprite <> nil) and (AmmoSprite <> nil) then
        if Total = 0 then
        begin
          AmmoEmptySprite.SetVisible(True);
          AmmoSprite.StopFrame(2);
        end else
        begin
          AmmoEmptySprite.SetVisible(False);
          AmmoSprite.StopFrame(1);
        end;
      { idWeapon::AmmoAvailable: what isn't in the clip }
      TxtAmmo.SetText(IntToStr(Max(0, Total - InClip)));
      TxtAmmo.SetStrokeInfo(True, 0.75, 1.5);
    end;
  end else
  begin
    FAmmoInfo.StopFrame(2);
    TxtAmmo := FAmmoInfo.NestedText(['info', 'txtVal']);
    if TxtAmmo <> nil then
    begin
      TxtAmmo.SetText(IntToStr(Total));
      TxtAmmo.SetStrokeInfo(True, 0.75, 1.5);
    end;
  end;
end;

procedure TD3SwfHud.SetIcons(const Holder: TSwfSpriteInstance; const Prefix: array of String;
  const MaterialName: String);
var
  Top, Bot: TSwfSpriteInstance;
  Path: array of String;
  I: Integer;
begin
  if (Holder = nil) or (MaterialName = '') then
    Exit;
  SetLength(Path, Length(Prefix) + 1);
  for I := 0 to High(Prefix) do
    Path[I] := Prefix[I];
  Path[High(Path)] := 'topImg';
  Top := Holder.Nested(Path);
  Path[High(Path)] := 'botImg';
  Bot := Holder.Nested(Path);
  if (Top <> nil) and (Bot <> nil) then
  begin
    Top.SetMaterial(SwfMaterialImage(MaterialName));
    Bot.SetMaterial(SwfMaterialImage(MaterialName));
  end;
end;

function WeaponIcon(const Game: TD3Game; const Slot: Integer): String;
var
  Def: TStringList;
begin
  Result := '';
  if (Slot < 0) or (Slot > High(Game.WeaponDefs)) or (Game.WeaponDefs[Slot] = '') then
    Exit;
  Def := Decls.EntityDef(Game.WeaponDefs[Slot]);
  if Def <> nil then
    Result := Def.Values['hudIcon'];
end;

procedure TD3SwfHud.UpdateWeaponStates(const Game: TD3Game);
var
  I, State, Ideal: Integer;
  Weapons: String;
  HasWeapons, Changed: Boolean;
  Pill: TSwfSpriteInstance;
begin
  if FWeaponPills = nil then
    Exit;
  Ideal := Game.IdealSlot;
  Weapons := '';
  HasWeapons := False;
  for I := 0 to High(Game.WeaponDefs) do
  begin
    State := 0;
    if Game.HasWeapon(I) then
    begin
      HasWeapons := True;
      if Game.WeaponDefs[I] <> '' then
        Inc(State);
      if Ideal = I then
        Inc(State);
    end;
    Weapons := Weapons + Chr(Ord('0') + State);
  end;
  { idPlayer::UpdateHudWeapon runs when the weapons or the ideal one
    change; the row's own frame script hides it at the start }
  if FWeapons = '' then
  begin
    FWeapons := Weapons;
    FSlot := Ideal;
    Exit;
  end;
  if (Weapons = FWeapons) and (Ideal = FSlot) then
    Exit;
  for I := 0 to High(Game.WeaponDefs) do
  begin
    Pill := FWeaponPills.Nested(['pill' + IntToStr(I)]);
    if Pill <> nil then
      Pill.StopFrame(Ord(Weapons[I + 1]) - Ord('0') + 1);
  end;
  FWeaponPills.SetVisible(HasWeapons);

  { idMenuScreen_HUD::GiveWeapon for a weapon new in the inventory }
  if FNewWeapon <> nil then
    for I := 0 to High(Game.WeaponDefs) do
      if (Weapons[I + 1] <> '0') and (FWeapons[I + 1] = '0') and (WeaponIcon(Game, I) <> '') then
      begin
        FNewWeapon.SetVisible(True);
        FNewWeapon.PlayFrame(2);
        SetIcons(FNewWeapon, [], WeaponIcon(Game, I));
      end;

  { the weapon's icon flashes when the ideal weapon changes }
  Changed := (Ideal <> FSlot) and (Ideal >= 0);
  if Changed and (FWeaponImg <> nil) and (WeaponIcon(Game, Ideal) <> '') then
  begin
    FWeaponImg.SetVisible(True);
    FWeaponImg.PlayFrame(2);
    SetIcons(FWeaponImg, [], WeaponIcon(Game, Ideal));
  end;
  FSlot := Ideal;
  FWeapons := Weapons;
end;

procedure TD3SwfHud.UpdateTipAndObjective(const Game: TD3Game);
var
  Title, Tip, Txt: TSwfTextInstance;
  Backing, Arrow, Spr: TSwfSpriteInstance;
  Complete: Boolean;
begin
  { idMenuScreen_HUD::ShowTip / HideTip }
  if (FTip <> nil) and (Game.TipText <> FTipText) then
  begin
    FTip.SetVisible(True);
    if Game.TipText <> '' then
    begin
      FTip.PlayFrame('rollOn');
      Title := FTip.NestedText(['info', 'txtTitle']);
      Tip := FTip.NestedText(['info', 'txtTip']);
      if Title <> nil then
      begin
        Title.SetText(Game.TipTitle);
        Title.SetStrokeInfo(True, 0.75, 1.5);
      end;
      if Tip <> nil then
      begin
        Tip.SetText(Game.TipText);
        Tip.SetStrokeInfo(True, 0.75, 1.5);
        Backing := FTip.Nested(['info', 'backing']);
        if Backing <> nil then
          Backing.StopFrame(Max(1, Tip.LineCount));
      end;
    end else
      FTip.PlayFrame('rollOff');
    FTipText := Game.TipText;
  end;

  { ShowObjective / HideObjective }
  if Game.ObjectiveNotice <> FObjectiveNotice then
  begin
    if Game.ObjectiveNotice <> '' then
    begin
      Complete := SameText(Game.ObjectiveNotice, 'Objective Complete');
      FObjectiveComplete_ := Complete;
      if Complete then
        Spr := FObjectiveComplete
      else
        Spr := FObjective;
      if Spr <> nil then
      begin
        Spr.SetVisible(True);
        Spr.PlayFrame('rollOn');
        Txt := Spr.NestedText(['info', 'txtComplete']);
        Arrow := Spr.Nested(['info', 'right_arrows']);
        if Txt <> nil then
        begin
          Txt.SetStrokeInfo(True, 0.9, 2.0);
          if Arrow <> nil then
            if Complete then
              Arrow.SetXPos(Txt.TextLength + 30)
            else
              Arrow.SetXPos(Txt.TextLength + 55);
        end;
        Txt := Spr.NestedText(['info', 'txtTitle']);
        if Txt <> nil then
        begin
          Txt.SetText(Game.ObjectiveNoticeTitle);
          Txt.SetStrokeInfo(True, 0.9, 2.0);
        end;
        if not Complete then
        begin
          Txt := Spr.NestedText(['info', 'txtDesc']);
          if Txt <> nil then
            Txt.SetText(Game.ObjectiveNoticeText);
        end;
      end;
    end else
    begin
      if FObjectiveComplete_ then
        Spr := FObjectiveComplete
      else
        Spr := FObjective;
      if Spr <> nil then
        Spr.PlayFrame('rollOff');
    end;
    FObjectiveNotice := Game.ObjectiveNotice;
  end;
end;

procedure TD3SwfHud.UpdateOxygen(const Game: TD3Game);
var
  Val: Integer;
  Info, Good, Bad: TSwfSpriteInstance;
  T: TSwfTextInstance;
begin
  if FOxygen = nil then
    Exit;
  if not Game.Airless then
  begin
    FOxygen.StopFrame(1);
    Exit;
  end;
  Val := EnsureRange(Game.AirPercent, 0, 100);
  if not FOxygen.Visible then
  begin
    FOxygen.SetVisible(True);
    FOxygen.PlayFrame('rollOn');
  end;
  Info := FOxygen.Nested(['info']);
  if Info <> nil then
    Info.StopFrame(Val + 1);
  Good := FOxygen.Nested(['goodFrame']);
  Bad := FOxygen.Nested(['badFrame']);
  if (Good <> nil) and (Bad <> nil) then
  begin
    Good.SetVisible(Val + 1 >= 36);
    Bad.SetVisible(Val + 1 < 36);
  end;
  T := FOxygen.NestedText(['info', 'txtHeading']);
  if T <> nil then
  begin
    T.SetText('#str_00100922');
    T.SetStrokeInfo(True, 0.9, 2.0);
  end;
  T := FOxygen.NestedText(['info', 'txtVal']);
  if T <> nil then
  begin
    T.SetText(IntToStr(Val));
    T.SetStrokeInfo(True, 0.9, 2.0);
  end;
end;

procedure TD3SwfHud.UpdateFlashlight(const Game: TD3Game);
var
  Life: TSwfSpriteInstance;
begin
  if FFlashlight = nil then
    Exit;
  if Game.MountedFlashlight and (Game.FlashlightBattery < 0.9999) then
  begin
    FFlashlight.StopFrame(2);
    FFlashlight.SetVisible(True);
    Life := FFlashlight.Nested(['info']);
    if Life <> nil then
      Life.StopFrame(Max(1, Trunc(Game.FlashlightBattery * 100)));
  end else
    FFlashlight.StopFrame(1);
end;

procedure TD3SwfHud.Pickup(const Text: String);
begin
  FPickups.Add(Text);
  { a long list while the HUD isn't updated (a cinematic) stays short }
  while FPickups.Count > 20 do
    FPickups.Delete(0);
end;

procedure TD3SwfHud.UpdatePickups;
var
  I: Integer;
  T: TSwfTextInstance;
  Shown: Boolean;
begin
  { idPlayer::UpdateHud: up to 5 lines once the list is back on frame 1 }
  if (FPickupInfo = nil) or (FPickups.Count = 0) or (FPickupInfo.CurrentFrame <> 1) then
    Exit;
  Shown := False;
  for I := 0 to 4 do
  begin
    T := FPickupInfo.NestedText(['item' + IntToStr(I), 'txtVal']);
    if FPickups.Count > 0 then
    begin
      if T <> nil then
      begin
        T.SetText(FPickups[0]);
        T.SetStrokeInfo(True, 0.6, 2.0);
      end;
      FPickups.Delete(0);
      Shown := True;
    end else
    if T <> nil then
      T.SetText('');
  end;
  if Shown then
  begin
    FPickupInfo.SetVisible(True);
    FPickupInfo.PlayFrame('rollOn');
  end;
end;

procedure TD3SwfHud.UpdateCursor(const Game: TD3Game; const Crosshair: Boolean);
var
  Wanted: Integer;
  Name: String;
  T: TSwfTextInstance;
  Top, Bot: TSwfSpriteInstance;

  procedure HideCursor(const C: TSwfSpriteInstance);
  begin
    if C <> nil then
    begin
      C.StopFrame(1);
      C.SetVisible(False);
    end;
  end;

begin
  { idPlayer::UpdateHud / UpdateFocus, idMenuScreen_HUD::UpdateCursorState }
  Name := '';
  if Game.TalkFocus <> nil then
  begin
    Wanted := CursorTalk;
    if (Game.TalkFocus.Model <> nil) and (Game.TalkFocus.Model.Entity <> nil) then
      Name := Game.TalkFocus.Model.Entity.Value('npc_name', 'Joe')
    else
      Name := 'Joe';
  end else
  if Crosshair then
    Wanted := CursorCombat
  else
    Wanted := CursorNone;
  if (Wanted = FCursor) and ((Wanted <> CursorTalk) or (Name = FTalkName)) then
    Exit;
  case Wanted of
    CursorNone:
      begin
        HideCursor(FCombatCursor);
        HideCursor(FTalkCursor);
        HideCursor(FGrabberCursor);
      end;
    CursorTalk:
      begin
        HideCursor(FCombatCursor);
        HideCursor(FGrabberCursor);
        if FTalkCursor <> nil then
        begin
          FTalkCursor.SetVisible(True);
          FTalkCursor.PlayFrame(2);
          Top := FTalkCursor.Nested(['backing', 'topBar']);
          Bot := FTalkCursor.Nested(['backing', 'botBar']);
          T := FTalkCursor.NestedText(['info', 'txtAction']);
          if T <> nil then
          begin
            T.SetText(D3LangString('#str_02036') + ' [E]');
            T.SetStrokeInfo(True, 0.75, 1.5);
            if Top <> nil then
              Top.SetXPos(T.TextLength);
          end;
          T := FTalkCursor.NestedText(['info', 'txtFocus']);
          if T <> nil then
          begin
            T.SetText(Name);
            T.SetStrokeInfo(True, 0.75, 1.5);
            if Bot <> nil then
              Bot.SetXPos(T.TextLength);
          end;
          T := FTalkCursor.NestedText(['talkPrompt', 'txtPrompt']);
          if T <> nil then
            T.SetText('');
        end;
      end;
    CursorCombat:
      begin
        HideCursor(FGrabberCursor);
        if FCursor = CursorTalk then
        begin
          HideCursor(FTalkCursor);
          if FCombatCursor <> nil then
          begin
            FCombatCursor.SetVisible(True);
            FCombatCursor.PlayFrame('rollOn');
          end;
        end else
        if FCombatCursor <> nil then
        begin
          FCombatCursor.SetVisible(True);
          FCombatCursor.StopFrame(2);
        end;
      end;
  end;
  FCursor := Wanted;
  FTalkName := Name;
end;

procedure TD3SwfHud.Update(const Game: TD3Game; const Seconds: Single;
  const Location: String; const Crosshair: Boolean);
begin
  if not FStarted then
  begin
    { the first frame's actions (stop at the start...) }
    FMovie.Update(0);
    FStarted := True;
  end;
  FTime := FTime + Seconds;
  { looked up again each frame: a frame of a parent can take a sprite
    away (like idSWF's script objects, which are only names) }
  FindSprites;
  UpdateHealthArmor(Game);
  UpdateStamina(Game);
  UpdateWeaponInfo(Game);
  UpdateWeaponStates(Game);
  if FLocationName <> nil then
  begin
    FLocationName.SetText(Location);
    FLocationName.SetStrokeInfo(True, 0.6, 2.0);
  end;
  UpdateTipAndObjective(Game);
  UpdateOxygen(Game);
  UpdateFlashlight(Game);
  UpdatePickups;
  UpdateCursor(Game, Crosshair);
  FMovie.Update(Seconds);
end;

end.
