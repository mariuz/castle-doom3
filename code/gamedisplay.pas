// The menu's display settings: brightness (Doom 3's r_brightness: the
// whole window, HUD and menus included, multiplied by it, like Doom 3's
// gamma ramp, R_SetColorMappings: each color channel times r_brightness,
// clamped), the window's size (r_mode, r_customWidth / r_customHeight)
// and vertical sync (r_swapInterval).
unit GameDisplay;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  CastleUIControls, CastleVectors, CastleWindow;

type
  { Put it in front of everything a view shows: it draws nothing at
    brightness 1, else a rectangle over the whole window that multiplies
    the colors under it. }
  TBrightnessOverlay = class(TCastleUserInterface)
  public
    constructor Create(AOwner: TComponent); override;
    procedure Render; override;
    { never: clicks and the mouse's focus go to the controls under it }
    function CapturesEventsAtPosition(const Position: TVector2): Boolean; override;
  end;

{ The brightness from the settings (r_brightness, 1 by default). }
function SettingsBrightness: Single;

{ The window's size from r_mode, when it isn't full screen (full screen
  keeps the desktop's resolution). Before the window opens, or resizing it. }
procedure ApplyWindowMode(const Window: TCastleWindow);

{ Vertical sync from r_swapInterval (0 off, 1 on), with the window's
  OpenGL context current. Only on Windows (wglSwapIntervalEXT); elsewhere
  the driver's default stays. Returns False when it couldn't be set. }
function ApplySwapInterval: Boolean;

implementation

uses
  Math, SysUtils,
  {$ifdef MSWINDOWS} CastleGL, {$endif}
  CastleGLUtils, CastleRenderOptions, CastleLog,
  Doom3Settings;

function SettingsBrightness: Single;
begin
  if Settings = nil then
    Result := 1
  else
    Result := EnsureRange(Settings.Float('r_brightness', 1), 0.25, 4);
end;

constructor TBrightnessOverlay.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FullSize := True;
end;

function TBrightnessOverlay.CapturesEventsAtPosition(const Position: TVector2): Boolean;
begin
  Result := False;
end;

procedure TBrightnessOverlay.Render;
var
  B: Single;
begin
  inherited;
  B := SettingsBrightness;
  if SameValue(B, 1, 0.001) then
    Exit;
  if B > 1 then
    { destination + destination * (B - 1), clamped by the frame buffer }
    DrawRectangle(RenderRect, Vector4(B - 1, B - 1, B - 1, 1), bsDstColor, bdOne, True)
  else
    { destination * B }
    DrawRectangle(RenderRect, Vector4(B, B, B, 1), bsZero, bdSrcColor, True);
end;

procedure ApplyWindowMode(const Window: TCastleWindow);
var
  W, H: Integer;
begin
  if (Window = nil) or Window.FullScreen then
    Exit;
  D3ModeSize(Round(Settings.Float('r_mode', -1)), W, H);
  if (Window.Width = W) and (Window.Height = H) then
    Exit;
  Window.Width := W;
  Window.Height := H;
  WritelnLog('GameDisplay', 'Window size %d x %d (r_mode %s)',
    [W, H, FloatToStr(Settings.Float('r_mode', -1))]);
end;

function ApplySwapInterval: Boolean;
var
  Interval: Integer;
begin
  Interval := Round(Settings.Float('r_swapinterval', 1));
  {$ifdef MSWINDOWS}
  Result := Assigned(wglSwapIntervalEXT) and wglSwapIntervalEXT(Interval);
  {$else}
  Result := False;
  {$endif}
  if Result then
    WritelnLog('GameDisplay', 'Vertical sync %s', [BoolToStr(Interval <> 0, 'on', 'off')])
  else
    WritelnLog('GameDisplay', 'Vertical sync %s: not supported here (the driver''s default stays)',
      [BoolToStr(Interval <> 0, 'on', 'off')]);
end;

end.
