{ Doom 3 style HUD: health / armor panel, ammo panel, crosshair, timed
  messages, damage flash, death screen. Registered for the CGE editor. }
unit Doom3Hud;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleVectors, CastleUIControls, CastleRectangles, CastleColors, CastleGLImages;

type
  { A damage blob on the screen (idPlayerView's screenBlob_t): an image on
    Doom 3's 640 x 480 screen, faded by Alpha. }
  TD3HudBlob = record
    ImageUrl: String;
    X, Y, W, H, Alpha: Single;
  end;

  TDoom3Hud = class(TCastleUserInterface)
  strict private
    FMessages: TStringList;
    FMessageTimes: array of Single;
    FVignette: TDrawableImage;
    FImages: specialize TObjectDictionary<String, TDrawableImage>;
    function Image(const Url: String): TDrawableImage;
  public
    Health, Armor: Integer;
    { stamina in percent (-1: none); a bar shows while it isn't full,
      like Doom 3's HUD }
    Stamina: Integer;
    AmmoText: String;
    FlashlightOn: Boolean;
    { Doom 3 BFG's mounted flashlight's battery in percent (-1: none) }
    FlashlightBattery: Integer;
    { the air left in a vacuum and the envirosuit's air time, in percent
      (-1: not shown), and that time's seconds }
    Air, Powerup, PowerupSeconds: Integer;
    Dead: Boolean;
    InfoText: String;
    { seconds since the player was hurt (the tunnel vision pulses) }
    DamageAge: Single;
    { the armor's screen effect: 1 fading to 0; its image ('': the HUD's
      own blue glow) }
    ArmorPulse: Single;
    ArmorImageUrl: String;
    { berserk's screen tint (0: off) and its image ('': the HUD's own) }
    BerserkAlpha: Single;
    BerserkImageUrl: String;
    { target_setinfluence's vision material over the screen (its alpha, 0:
      off); without an image (a colorProcess program) the view is tinted
      red }
    InfluenceAlpha: Single;
    { a character ready to talk in front of the view (idPlayer's
      focusCharacter): the crosshair says so }
    TalkCursor: Boolean;
    InfluenceImageUrl: String;
    { Doom 3's HUD GUI draws the health, ammo, tips, objectives, radio and
      messages: ours only the crosshair and the screen effects }
    GuiHud: Boolean;
    { Doom 3 BFG's Flash HUD draws its own crosshairs }
    NoCrosshair: Boolean;
    { invisibility: a cold rim on the screen's edges }
    Invisible: Boolean;
    Blobs: array of TD3HudBlob;
    { a tip (target_tip): a box at the top center }
    TipTitle, TipText: String;
    { 'New Objective' / 'Objective Complete' with the objective (bottom
      center) }
    ObjectiveNotice, ObjectiveTitle, ObjectiveText: String;
    { the radio indicator (func_radiochatter) }
    RadioChatter: Boolean;
    RadioTime: Single;
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure ShowMessage(const S: String; const Seconds: Single = 3);
    procedure Update(const SecondsPassed: Single; var HandleInput: Boolean); override;
    procedure Render; override;
  end;

implementation

uses
  Math,
  CastleGLUtils, CastleControls, CastleComponentSerialize, CastleImages, CastleRenderOptions;

constructor TDoom3Hud.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FullSize := True;
  FMessages := TStringList.Create;
  Health := 100;
  Stamina := -1;
  Air := -1;
  Powerup := -1;
  AmmoText := 'PISTOL';
  DamageAge := 1000;
  FImages := specialize TObjectDictionary<String, TDrawableImage>.Create([doOwnsValues]);
end;

destructor TDoom3Hud.Destroy;
begin
  FreeAndNil(FVignette);
  FImages.Free;
  FMessages.Free;
  inherited Destroy;
end;

procedure TDoom3Hud.ShowMessage(const S: String; const Seconds: Single);
begin
  FMessages.Add(S);
  SetLength(FMessageTimes, FMessages.Count);
  FMessageTimes[FMessages.Count - 1] := Seconds;
  while FMessages.Count > 5 do
  begin
    FMessages.Delete(0);
    Move(FMessageTimes[1], FMessageTimes[0], SizeOf(Single) * FMessages.Count);
    SetLength(FMessageTimes, FMessages.Count);
  end;
end;

procedure TDoom3Hud.Update(const SecondsPassed: Single; var HandleInput: Boolean);
var
  I: Integer;
begin
  inherited Update(SecondsPassed, HandleInput);
  for I := FMessages.Count - 1 downto 0 do
  begin
    FMessageTimes[I] := FMessageTimes[I] - SecondsPassed;
    if FMessageTimes[I] <= 0 then
    begin
      FMessages.Delete(I);
      if I < High(FMessageTimes) then
        Move(FMessageTimes[I + 1], FMessageTimes[I], SizeOf(Single) * (High(FMessageTimes) - I));
      SetLength(FMessageTimes, FMessages.Count);
    end;
  end;
end;

function TDoom3Hud.Image(const Url: String): TDrawableImage;
begin
  if not FImages.TryGetValue(Url, Result) then
  begin
    try
      Result := TDrawableImage.Create(Url);
    except
      on E: Exception do
        Result := nil;
    end;
    FImages.Add(Url, Result);
  end;
end;

{ A dark ring towards the screen's edges, clear in the middle (the shape
  of Doom 3's textures/decals/tunnel). }
function MakeVignette: TRGBAlphaImage;
const
  N = 128;
var
  X, Y: Integer;
  R, A: Single;
  P: PVector4Byte;
begin
  Result := TRGBAlphaImage.Create(N, N);
  for Y := 0 to N - 1 do
    for X := 0 to N - 1 do
    begin
      R := Sqrt(Sqr((X + 0.5) / N * 2 - 1) + Sqr((Y + 0.5) / N * 2 - 1)) / Sqrt(2);
      A := EnsureRange((R - 0.3) / 0.7, 0, 1);
      A := A * A * (3 - 2 * A);
      P := Result.PixelPtr(X, Y);
      P^ := Vector4Byte(255, 255, 255, Round(A * 255));
    end;
end;

procedure TDoom3Hud.Render;
const
  Cyan: TCastleColor = (X: 0.55; Y: 0.85; Z: 1.0; W: 0.95);
  PanelColor: TCastleColor = (X: 0.02; Y: 0.08; Z: 0.12; W: 0.6);
var
  R: TFloatRectangle;
  CX, CY, S: Single;
  I: Integer;
  HealthColor: TCastleColor;
  Img: TDrawableImage;
  Strength: Single;
begin
  inherited Render;
  R := RenderRect;
  S := UIScale;

  { damage blobs (blood) on Doom 3's 640 x 480 screen }
  for I := 0 to High(Blobs) do
  begin
    Img := Image(Blobs[I].ImageUrl);
    if Img = nil then
      Continue;
    Img.Color := Vector4(1, 1, 1, Blobs[I].Alpha);
    Img.Draw(FloatRectangle(R.Left + Blobs[I].X / 640 * R.Width,
      R.Top - (Blobs[I].Y + Blobs[I].H) / 480 * R.Height,
      Blobs[I].W / 640 * R.Width, Blobs[I].H / 480 * R.Height));
  end;

  { a demonic influence's vision (idPlayerView::InfluenceVision) }
  if (InfluenceAlpha > 0) and (InfluenceImageUrl <> '') then
  begin
    Img := Image(InfluenceImageUrl);
    if Img <> nil then
    begin
      Img.Color := Vector4(1, 1, 1, InfluenceAlpha);
      Img.Draw(R);
    end;
  end else
  if InfluenceAlpha > 0 then
    { colorProcess.vfp towards red: the view multiplied by a red }
    DrawRectangle(R, Vector4(1, 1 - 0.85 * InfluenceAlpha, 1 - 0.85 * InfluenceAlpha, 1),
      bsDstColor, bdZero, True);
  { berserk (idPlayerView: textures/decals/berserk) }
  if (BerserkAlpha > 0) and not Dead then
  begin
    Img := nil;
    if BerserkImageUrl <> '' then
      Img := Image(BerserkImageUrl);
    if Img <> nil then
    begin
      Img.Color := Vector4(1, 1, 1, BerserkAlpha);
      Img.Draw(R);
    end else
    begin
      DrawRectangle(R, Vector4(0.6, 0, 0, 0.1 * BerserkAlpha));
      if FVignette = nil then
        FVignette := TDrawableImage.Create(MakeVignette, True, True);
      FVignette.Color := Vector4(0.8, 0.05, 0, 0.55 * BerserkAlpha);
      FVignette.Draw(R);
    end;
  end;
  { invisibility: the edges shimmer cold }
  if Invisible and not Dead then
  begin
    if FVignette = nil then
      FVignette := TDrawableImage.Create(MakeVignette, True, True);
    FVignette.Color := Vector4(0.5, 0.8, 1, 0.25 + 0.1 * Sin(Now * 86400 * 4));
    FVignette.Draw(R);
  end;

  { armor feedback (idPlayerView: armorViewEffect over the screen for
    250 ms after armor took a hit) }
  if (ArmorPulse > 0) and not Dead then
  begin
    Img := nil;
    if ArmorImageUrl <> '' then
      Img := Image(ArmorImageUrl);
    if Img <> nil then
    begin
      Img.Color := Vector4(1, 1, 1, ArmorPulse);
      Img.Draw(R);
    end else
    begin
      if FVignette = nil then
        FVignette := TDrawableImage.Create(MakeVignette, True, True);
      FVignette.Color := Vector4(0.35, 0.7, 1, ArmorPulse * 0.8);
      FVignette.Draw(R);
    end;
  end;

  { tunnel vision (idPlayerView: textures/decals/tunnel with the health
    and the last damage time): darker edges as health goes down, a red
    pulse at each hit }
  Strength := (1 - EnsureRange(Health / 100, 0, 1)) * 0.55 + Max(0, 1 - DamageAge / 0.4) * 0.4;
  if (Strength > 0.01) and not Dead then
  begin
    if FVignette = nil then
      FVignette := TDrawableImage.Create(MakeVignette, True, True);
    FVignette.Color := Vector4(0.45, 0, 0, Min(1, Strength));
    FVignette.Draw(R);
  end;

  if Dead then
  begin
    DrawRectangle(R, Vector4(0.25, 0, 0, 0.55));
    UIFont.Print(R.Left + (R.Width - UIFont.TextWidth('YOU ARE DEAD')) / 2, R.Bottom + R.Height / 2 + 4 * S,
      Vector4(1, 0.3, 0.2, 1), 'YOU ARE DEAD');
    UIFont.Print(R.Left + (R.Width - UIFont.TextWidth('press fire to restart')) / 2,
      R.Bottom + R.Height / 2 - UIFont.Height - 4 * S, Vector4(1, 0.3, 0.2, 1), 'press fire to restart');
    Exit;
  end;

  { crosshair }
  CX := R.Left + R.Width / 2;
  CY := R.Bottom + R.Height / 2;
  if not NoCrosshair then
  begin
    DrawRectangle(FloatRectangle(CX - 1 * S, CY - 8 * S, 2 * S, 5 * S), Cyan);
    DrawRectangle(FloatRectangle(CX - 1 * S, CY + 3 * S, 2 * S, 5 * S), Cyan);
    DrawRectangle(FloatRectangle(CX - 8 * S, CY - 1 * S, 5 * S, 2 * S), Cyan);
    DrawRectangle(FloatRectangle(CX + 3 * S, CY - 1 * S, 5 * S, 2 * S), Cyan);
  end;
  if TalkCursor and not NoCrosshair then
    UIFont.PrintRect(FloatRectangle(CX - 100 * S, CY - 40 * S, 200 * S, 24 * S), Cyan, 'TALK', hpMiddle, vpMiddle);

  if GuiHud then
  begin
    if InfoText <> '' then
      UIFont.Print(R.Left + 20 * S, R.Bottom + 100 * S, Vector4(0.7, 0.7, 0.7, 0.8), InfoText);
    Exit;
  end;

  { health / armor (bottom left) }
  DrawRectangle(FloatRectangle(R.Left + 20 * S, R.Bottom + 20 * S, 300 * S, 70 * S), PanelColor);
  if Health > 25 then
    HealthColor := Cyan
  else
    HealthColor := Vector4(1, 0.25, 0.15, 1);
  UIFont.Print(R.Left + 34 * S, R.Bottom + 56 * S, HealthColor,
    Format('HEALTH  %d', [Health]));
  UIFont.Print(R.Left + 34 * S, R.Bottom + 30 * S, Cyan, Format('ARMOR   %d', [Armor]));
  DrawRectangle(FloatRectangle(R.Left + 190 * S, R.Bottom + 58 * S, 110 * S * Max(0, Min(100, Health)) / 100,
    12 * S), HealthColor);
  if (Stamina >= 0) and (Stamina < 100) then
  begin
    DrawRectangle(FloatRectangle(R.Left + 190 * S, R.Bottom + 34 * S, 110 * S, 6 * S),
      Vector4(0.2, 0.2, 0.1, 0.8));
    DrawRectangle(FloatRectangle(R.Left + 190 * S, R.Bottom + 34 * S, 110 * S * Stamina / 100, 6 * S),
      Vector4(1, 0.85, 0.3, 1));
  end;
  { the air in a vacuum, the envirosuit's air time (above the health) }
  if Air >= 0 then
  begin
    UIFont.Print(R.Left + 34 * S, R.Bottom + 100 * S, Vector4(1, 0.55, 0.1, 1), Format('AIR     %d', [Air]));
    DrawRectangle(FloatRectangle(R.Left + 190 * S, R.Bottom + 104 * S, 110 * S, 8 * S),
      Vector4(0.2, 0.2, 0.1, 0.8));
    DrawRectangle(FloatRectangle(R.Left + 190 * S, R.Bottom + 104 * S, 110 * S * Max(0, Min(100, Air)) / 100, 8 * S),
      Vector4(1, 0.55, 0.1, 1));
  end;
  if Powerup >= 0 then
  begin
    UIFont.Print(R.Left + 34 * S, R.Bottom + 126 * S, Cyan, Format('ENVIRO  %d s', [PowerupSeconds]));
    DrawRectangle(FloatRectangle(R.Left + 190 * S, R.Bottom + 130 * S, 110 * S, 8 * S),
      Vector4(0.2, 0.2, 0.1, 0.8));
    DrawRectangle(FloatRectangle(R.Left + 190 * S, R.Bottom + 130 * S, 110 * S * Max(0, Min(100, Powerup)) / 100, 8 * S),
      Vector4(0.4, 0.9, 0.95, 1));
  end;

  { weapon / flashlight (bottom right) }
  { wide enough for "TEST SHOTGUN  7 / 16    KILLS 10" }
  DrawRectangle(FloatRectangle(R.Right - 440 * S, R.Bottom + 20 * S, 420 * S, 70 * S), PanelColor);
  UIFont.Print(R.Right - 426 * S, R.Bottom + 56 * S, Cyan, AmmoText);
  if FlashlightBattery >= 0 then
  begin
    { a battery bar like the BFG HUD's flashlight meter }
    if FlashlightOn then
      UIFont.Print(R.Right - 426 * S, R.Bottom + 30 * S, Vector4(1, 0.95, 0.6, 1), 'FLASHLIGHT ON  (F)')
    else
      UIFont.Print(R.Right - 426 * S, R.Bottom + 30 * S, Cyan, 'FLASHLIGHT     (F)');
    DrawRectangle(FloatRectangle(R.Right - 160 * S, R.Bottom + 34 * S, 110 * S, 6 * S),
      Vector4(0.2, 0.2, 0.1, 0.8));
    DrawRectangle(FloatRectangle(R.Right - 160 * S, R.Bottom + 34 * S, 110 * S * FlashlightBattery / 100, 6 * S),
      Vector4(1, 0.95, 0.6, 1));
  end else
  if FlashlightOn then
    UIFont.Print(R.Right - 426 * S, R.Bottom + 30 * S, Vector4(1, 0.95, 0.6, 1), 'FLASHLIGHT ON  (F)')
  else
    UIFont.Print(R.Right - 426 * S, R.Bottom + 30 * S, Cyan, 'FLASHLIGHT     (F)');

  { messages (top left) }
  for I := 0 to FMessages.Count - 1 do
    UIFont.Print(R.Left + 20 * S, R.Top - (40 + 26 * I) * S, Vector4(1, 1, 1, Min(1, FMessageTimes[I])),
      FMessages[I]);

  { a tip: a panel at the top center with its title and text }
  if TipText <> '' then
  begin
    Strength := Max(UIFont.TextWidth(TipTitle), UIFont.TextWidth(TipText)) + 48 * S;
    DrawRectangle(FloatRectangle(CX - Strength / 2, R.Top - 150 * S, Strength, 72 * S), PanelColor);
    DrawRectangle(FloatRectangle(CX - Strength / 2, R.Top - 150 * S, Strength, 2 * S), Cyan);
    DrawRectangle(FloatRectangle(CX - Strength / 2, R.Top - 80 * S, Strength, 2 * S), Cyan);
    UIFont.Print(CX - UIFont.TextWidth(TipTitle) / 2, R.Top - 108 * S, Cyan, TipTitle);
    UIFont.Print(CX - UIFont.TextWidth(TipText) / 2, R.Top - 138 * S, Vector4(1, 1, 1, 1), TipText);
  end;

  { an objective notice at the bottom center: the notice, the title, the text }
  if ObjectiveNotice <> '' then
  begin
    Strength := Max(UIFont.TextWidth(ObjectiveNotice), Max(UIFont.TextWidth(ObjectiveTitle),
      UIFont.TextWidth(ObjectiveText))) + 48 * S;
    DrawRectangle(FloatRectangle(CX - Strength / 2, R.Bottom + 110 * S, Strength, 96 * S), PanelColor);
    UIFont.Print(CX - UIFont.TextWidth(ObjectiveNotice) / 2, R.Bottom + 178 * S, Vector4(1, 0.85, 0.3, 1),
      ObjectiveNotice);
    UIFont.Print(CX - UIFont.TextWidth(ObjectiveTitle) / 2, R.Bottom + 150 * S, Cyan, ObjectiveTitle);
    UIFont.Print(CX - UIFont.TextWidth(ObjectiveText) / 2, R.Bottom + 122 * S, Vector4(1, 1, 1, 1), ObjectiveText);
  end;

  { radio chatter: a blinking indicator at the top right }
  if RadioChatter then
    UIFont.Print(R.Right - 20 * S - UIFont.TextWidth('RADIO ...'), R.Top - 40 * S,
      Vector4(1, 0.9, 0.5, 0.6 + 0.4 * Sin(RadioTime * 8)), 'RADIO ...');

  if InfoText <> '' then
    UIFont.Print(R.Left + 20 * S, R.Bottom + 100 * S, Vector4(0.7, 0.7, 0.7, 0.8), InfoText);
end;

initialization
  RegisterSerializableComponent(TDoom3Hud, 'Doom 3 HUD');
end.
