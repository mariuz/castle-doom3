{ A GUI's renderDef windows (Doom 3's idRenderWindow: the title menu's
  turning Mars): a static model lit by one point light, rendered with
  CastleViewport into a texture the GUI's quad shows (Doom3GuiGL). }
unit Doom3GuiModel;

{$I castleconf.inc}

interface

uses
  Classes, Generics.Collections,
  CastleVectors, CastleViewport, CastleTransform, CastleScene, CastleCameras, CastleUIControls,
  CastleGLImages, CastleGLUtils,
  Doom3Gui, Doom3GuiGL;

type
  TD3GuiModels = class
  strict private
    type
      { one window's model }
      TView = class
        ModelName: String;
        Viewport: TCastleViewport;
        Camera: TCastleCamera;
        Scene: TCastleScene;
        Light: TCastlePointLight;
        Texture: TGLTextureId;
        Target: TGLRenderToTexture;
        Width, Height: Integer;
        destructor Destroy; override;
      end;
    var
      FViews: specialize TObjectDictionary<TD3GuiWindow, TView>;
    procedure BuildView(const V: TView; const ModelName: String);
  public
    constructor Create;
    destructor Destroy; override;
    { Render the models of the windows recorded last (TD3Gui.ModelWindows)
      and give their textures to Control. Call it in a Render, before
      Control draws. }
    procedure Render(const Container: TCastleContainer; const Gui: TD3Gui; const Control: TD3GuiGLControl);
  end;

implementation

uses
  {$ifdef FPC} CastleGL, {$else} OpenGL, OpenGLext, {$endif}
  SysUtils, Math, X3DNodes, CastleLog, CastleImages, CastleColors, CastleRectangles, CastleProjection,
  CastleUtils, CastleRenderContext,
  Doom3Files, Doom3MapFile, Doom3StaticModels, Doom3Level;

destructor TD3GuiModels.TView.Destroy;
begin
  FreeAndNil(Viewport);
  FreeAndNil(Target);
  FreeTexture(Texture);
  inherited Destroy;
end;

constructor TD3GuiModels.Create;
begin
  inherited Create;
  FViews := specialize TObjectDictionary<TD3GuiWindow, TView>.Create([doOwnsValues]);
end;

destructor TD3GuiModels.Destroy;
begin
  FreeAndNil(FViews);
  inherited Destroy;
end;

procedure TD3GuiModels.BuildView(const V: TView; const ModelName: String);
const
  { Doom 3's default light: 300 units around, r_lightScale 2 }
  LightRadius = 300;
  LightScale = 2;
var
  Model: TD3StaticModel;
begin
  V.ModelName := ModelName;
  V.Viewport := TCastleViewport.Create(nil);
  V.Viewport.Transparent := False;
  { its size is the texture's, not the window's }
  V.Viewport.EnableUIScaling := False;
  V.Viewport.BackgroundColor := Vector4(0, 0, 0, 0);
  V.Camera := TCastleCamera.Create(V.Viewport);
  V.Camera.ProjectionNear := 1;
  V.Camera.ProjectionType := ptPerspective;
  V.Camera.Perspective.FieldOfViewAxis := faHorizontal;
  V.Camera.Perspective.FieldOfView := Pi / 2;
  V.Viewport.Items.Add(V.Camera);
  V.Viewport.Camera := V.Camera;
  V.Light := TCastlePointLight.Create(V.Viewport);
  V.Light.Intensity := LightScale;
  V.Light.Radius := LightRadius;
  { its images fade it to nothing at the radius, about 1 - d / 300 where a
    GUI's model is (0.57 at 130, 0.43 at 170) }
  V.Light.Attenuation := Vector3(0, 1 / 75, 0);
  V.Light.Shadows := False;
  V.Viewport.Items.Add(V.Light);
  Model := StaticModels.Model(ModelName);
  if Model = nil then
  begin
    WritelnLog('Doom3GuiModel', 'No static model "%s" for a GUI', [ModelName]);
    Exit;
  end;
  V.Scene := TCastleScene.Create(V.Viewport);
  V.Scene.Load(Model.BuildNode, True);
  V.Viewport.Items.Add(V.Scene);
  WritelnLog('Doom3GuiModel', 'GUI model "%s": %d triangles', [ModelName, Model.TriangleCount]);
end;

procedure TD3GuiModels.Render(const Container: TCastleContainer; const Gui: TD3Gui; const Control: TD3GuiGLControl);
var
  W: TD3GuiWindow;
  V: TView;
  I: Integer;
  Name: String;
  Id: TGLuint;
  Color, Origin: TVector4;
  OldAmbient: TVector3;
begin
  for I := 0 to Gui.ModelWindows.Count - 1 do
  begin
    W := Gui.ModelWindows[I];
    Name := W.Prop('model');
    if not FViews.TryGetValue(W, V) then
    begin
      V := TView.Create;
      FViews.Add(W, V);
      BuildView(V, Name);
    end;
    if V.Scene = nil then
      Continue;
    if (V.Target = nil) or (V.Width <> W.ModelWidth) or (V.Height <> W.ModelHeight) then
    begin
      FreeAndNil(V.Target);
      FreeTexture(V.Texture);
      V.Width := W.ModelWidth;
      V.Height := W.ModelHeight;
      { made here: LoadGLTexture sizes it up to a power of 2 }
      glGenTextures(1, @Id);
      V.Texture := TGLTextureId(Id);
      glBindTexture(GL_TEXTURE_2D, Id);
      glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, V.Width, V.Height, 0, GL_RGBA, GL_UNSIGNED_BYTE, nil);
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
      glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
      V.Target := TGLRenderToTexture.Create(V.Width, V.Height);
      V.Target.Buffer := tbColor;
      V.Target.SetTexture(V.Texture, GL_TEXTURE_2D);
      V.Target.GLContextOpen;
      V.Viewport.FullSize := False;
      V.Viewport.Width := V.Width;
      V.Viewport.Height := V.Height;
    end;
    { idRenderWindow::Render and Draw: the view looks along +x }
    Origin := Gui.PropVec4(W, 'modelorigin');
    V.Scene.Translation := D3ToCge(Vector3(Origin.X, Origin.Y, Origin.Z));
    Origin := Gui.PropVec4(W, 'modelrotate');
    SetD3Rotation(V.Scene, AnglesMatrix(Vector3(Origin.X, Origin.Y, Origin.Z)));
    Origin := Gui.PropVec4(W, 'lightorigin');
    V.Light.Translation := D3ToCge(Vector3(Origin.X, Origin.Y, Origin.Z));
    Color := Gui.PropVec4(W, 'lightcolor');
    V.Light.Color := Vector3(Color.X, Color.Y, Color.Z);
    Origin := Gui.PropVec4(W, 'viewoffset');
    V.Camera.SetView(D3ToCge(Vector3(Origin.X, Origin.Y, Origin.Z)), D3ToCge(Vector3(1, 0, 0)), D3ToCge(Vector3(0, 0, 1)));
    OldAmbient := RenderContext.GlobalAmbient;
    RenderContext.GlobalAmbient := TVector3.Zero;
    V.Target.RenderBegin;
    try
      Container.RenderControl(V.Viewport, Rectangle(0, 0, V.Width, V.Height));
    finally
      V.Target.RenderEnd;
      RenderContext.GlobalAmbient := OldAmbient;
    end;
    Control.SetImageTexture(W.ModelImage, V.Texture);
  end;
end;

end.
