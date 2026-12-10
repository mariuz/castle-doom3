// The menu's display settings: brightness (Doom 3's r_brightness: the
// whole window, HUD and menus included, multiplied by it, like Doom 3's
// gamma ramp, R_SetColorMappings: each color channel times r_brightness,
// clamped) and gamma (r_gamma: then each channel is
// pow(min(c * r_brightness, 1), 1 / r_gamma), in a shader over a copy of the
// frame), the window's size (r_mode, r_customWidth / r_customHeight)
// and vertical sync (r_swapInterval).
unit GameDisplay;

{$mode objfpc}{$H+}

interface

uses
  Classes,
  CastleUIControls, CastleVectors, CastleWindow, CastleGLImages, CastleGLShaders;

type
  { Put it in front of everything a view shows: it draws nothing at
    brightness 1, else a rectangle over the whole window that multiplies
    the colors under it. }
  TBrightnessOverlay = class(TCastleUserInterface)
  strict private
    { gamma: the frame copied into FCopy's texture, drawn back by FShader }
    FCopy: TDrawableImage;
    procedure RenderGamma(const B, G: Single);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure GLContextClose; override;
    procedure Render; override;
    { never: clicks and the mouse's focus go to the controls under it }
    function CapturesEventsAtPosition(const Position: TVector2): Boolean; override;
  end;

{ The brightness from the settings (r_brightness, 1 by default). }
function SettingsBrightness: Single;

{ The gamma from the settings (r_gamma, 1 by default, 0.5 to 3). }
function SettingsGamma: Single;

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
  CastleGL, CastleImages, CastleRectangles, CastleUtils,
  CastleGLUtils, CastleRenderOptions, CastleLog,
  Doom3Settings;

const
  GammaVertexShader =
    'attribute vec2 vertex;' + LineEnding +
    'attribute vec2 tex_coord;' + LineEnding +
    'uniform vec2 viewport_size;' + LineEnding +
    'varying vec2 tex_coord_frag;' + LineEnding +
    'void main(void)' + LineEnding +
    '{' + LineEnding +
    '  gl_Position = vec4(vertex * 2.0 / viewport_size - vec2(1.0), 0.0, 1.0);' + LineEnding +
    '  tex_coord_frag = tex_coord;' + LineEnding +
    '}' + LineEnding;
  { R_SetColorMappings' table: min(c * brightness, 1) ^ (1 / gamma) }
  GammaFragmentShader =
    'varying vec2 tex_coord_frag;' + LineEnding +
    'uniform sampler2D image_texture;' + LineEnding +
    'uniform float d3_brightness;' + LineEnding +
    'uniform float d3_inv_gamma;' + LineEnding +
    'void main(void)' + LineEnding +
    '{' + LineEnding +
    '  vec3 c = min(texture2D(image_texture, tex_coord_frag).rgb * d3_brightness, vec3(1.0));' + LineEnding +
    '  gl_FragColor = vec4(pow(c, vec3(d3_inv_gamma)), 1.0);' + LineEnding +
    '}' + LineEnding;

var
  { one program for every overlay (the menu's and the game's) }
  GammaShader: TGLSLProgram;
  GammaShaderFailed: Boolean;

function SettingsBrightness: Single;
begin
  if Settings = nil then
    Result := 1
  else
    Result := EnsureRange(Settings.Float('r_brightness', 1), 0.25, 4);
end;

function SettingsGamma: Single;
begin
  if Settings = nil then
    Result := 1
  else
    Result := EnsureRange(Settings.Float('r_gamma', 1), 0.5, 3);
end;

constructor TBrightnessOverlay.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FullSize := True;
end;

destructor TBrightnessOverlay.Destroy;
begin
  FreeAndNil(FCopy);
  inherited;
end;

procedure TBrightnessOverlay.GLContextClose;
begin
  FreeAndNil(FCopy);
  FreeAndNil(GammaShader);
  GammaShaderFailed := False;
  inherited;
end;

procedure TBrightnessOverlay.RenderGamma(const B, G: Single);
var
  R: TRectangle;
begin
  R := RenderRect.Round;
  if (R.Width <= 0) or (R.Height <= 0) then
    Exit;
  if GammaShader = nil then
  begin
    GammaShader := TGLSLProgram.Create;
    try
      GammaShader.Name := 'TBrightnessOverlay gamma';
      GammaShader.AttachVertexShader(GammaVertexShader);
      GammaShader.AttachFragmentShader(GammaFragmentShader);
      GammaShader.Link;
      WritelnLog('GameDisplay', 'Gamma %s: a shader over a copy of the frame', [FormatFloat('0.##', G)]);
    except
      on E: Exception do
      begin
        WritelnWarning('GameDisplay', 'Gamma shader failed: %s', [E.Message]);
        FreeAndNil(GammaShader);
        GammaShaderFailed := True;
        Exit;
      end;
    end;
  end;
  if (FCopy = nil) or (FCopy.Width <> Cardinal(R.Width)) or (FCopy.Height <> Cardinal(R.Height)) then
  begin
    FreeAndNil(FCopy);
    FCopy := TDrawableImage.Create(TRGBImage.Create(R.Width, R.Height), False, True);
    FCopy.Alpha := acNone;
    FCopy.CustomShader := GammaShader;
  end;
  { the frame under the overlay (the window's or the screenshot's
    framebuffer: the one bound) }
  glBindTexture(GL_TEXTURE_2D, FCopy.Texture);
  glCopyTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, R.Left, R.Bottom, R.Width, R.Height);
  glBindTexture(GL_TEXTURE_2D, 0);
  GammaShader.Uniform('d3_brightness').SetValue(B);
  GammaShader.Uniform('d3_inv_gamma').SetValue(1 / G);
  FCopy.Draw(R);
end;

function TBrightnessOverlay.CapturesEventsAtPosition(const Position: TVector2): Boolean;
begin
  Result := False;
end;

procedure TBrightnessOverlay.Render;
var
  B, G: Single;
begin
  inherited;
  B := SettingsBrightness;
  G := SettingsGamma;
  if not SameValue(G, 1, 0.001) and not GammaShaderFailed then
  begin
    RenderGamma(B, G);
    Exit;
  end;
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
