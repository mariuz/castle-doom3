{
  Copyright 2026 Castle Doom 3 developers.

  Drawing a recorded Doom 3 GUI (Doom3Gui's RecordGuiQuads) on the GPU:
  textured quads, a texture per image, one draw call per run of quads that
  share a texture and a blend mode. The HUD uses it (the software painter
  took ~14 ms a redraw at 1333 x 750, 7% of a fight's frames).
}

unit Doom3GuiGL;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleVectors, CastleUIControls, CastleImages, CastleGLUtils, CastleGLShaders,
  CastleGLImages, CastleRenderContext, CastleRectangles,
  Doom3Gui;

type
  { Draws Quads (filling its parent, the recorded size stretched over it). }
  TD3GuiGLControl = class(TCastleUserInterface)
  strict private
    type
      TVertex = packed record
        Position, TexCoord: TVector2;
        Color: TVector4;
        { Z: 1 weighed by the mask's alpha, 2 weighed and added, 0 no mask }
        Mask: TVector3;
      end;
      TTextureKey = record
        Image: TCastleImage;
        Kind: TGuiQuadKind;
        Wrap: TGuiWrap;
      end;
      TTextureEntry = record
        Texture: TGLTextureId;
        Generation: Integer;
      end;
    var
      FQuads: TGuiQuadList;
      FProgram: TGLSLProgram;
      FVao: TVertexArrayObject;
      FVbo: TGLBuffer;
      FVboSize: Cardinal;
      FVertices: array of TVertex;
      FTextures: specialize TDictionary<TTextureKey, TTextureEntry>;
      { SetImageTexture's }
      FGiven: specialize TDictionary<TCastleImage, TGLTextureId>;
      FWhite: TGLTextureId;
      { DrawToTexture's framebuffer }
      FTarget: TGLRenderToTexture;
      FFailed: Boolean;
    function TextureFor(const Q: TGuiQuad; const Generation: Integer): TGLTextureId;
    procedure DrawList(const List: TGuiQuadList; const RR: TFloatRectangle);
    procedure FreeResources;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Render; override;
    procedure GLContextClose; override;
    { what is drawn: record into it (RecordGuiQuads) }
    property Quads: TGuiQuadList read FQuads;
    { Draw List filling a texture of Size x Size pixels (a level's GUI
      surface; the texture is made again smaller and smaller, its mipmaps).
      Its alpha stays. }
    procedure DrawToTexture(const List: TGuiQuadList; const Texture: TGLTextureId; const Size: Integer);
    { Record a whole screen GUI (the menu, the PDA: over black, with its
      cursor) at this control's size. }
    procedure RecordScreen(const Gui: TD3Gui);
    { Image's quads show Texture (not owned; a renderDef's model) }
    procedure SetImageTexture(const Image: TCastleImage; const Texture: TGLTextureId);
    { the textures of images no longer recorded can go (a GUI loaded again) }
    procedure ForgetTextures;
    { the GPU can draw it (shaders, not fixed function) }
    class function Supported: Boolean;
  end;

{ A white image whose alpha is a glyph page's coverage. }
function CoverageImage(const Src: TCastleImage): TRGBAlphaImage;

implementation

uses
  {$ifdef FPC} CastleGL, {$else} OpenGL, OpenGLext, {$endif}
  Math, CastleLog, CastleUtils, CastleRenderOptions, CastleInternalGLUtils;

const
  VertexShader =
    'attribute vec2 vertex;' + LineEnding +
    'attribute vec2 tex_coord;' + LineEnding +
    'attribute vec4 color;' + LineEnding +
    'uniform vec2 viewport_size;' + LineEnding +
    'varying vec2 tex_coord_frag;' + LineEnding +
    'varying vec4 color_frag;' + LineEnding +
    'varying vec3 mask_frag;' + LineEnding +
    'attribute vec3 mask;' + LineEnding +
    'void main(void)' + LineEnding +
    '{' + LineEnding +
    '  gl_Position = vec4(vertex * 2.0 / viewport_size - vec2(1.0), 0.0, 1.0);' + LineEnding +
    '  tex_coord_frag = tex_coord;' + LineEnding +
    '  color_frag = color;' + LineEnding +
    '  mask_frag = mask;' + LineEnding +
    '}';
  { the texture times the color; additive quads have alpha 0 in their color
    (blending One, One adds the rgb) }
  FragmentShader =
    'varying vec2 tex_coord_frag;' + LineEnding +
    'varying vec4 color_frag;' + LineEnding +
    'varying vec3 mask_frag;' + LineEnding +
    'uniform sampler2D image_texture;' + LineEnding +
    'uniform sampler2D mask_texture;' + LineEnding +
    'void main(void)' + LineEnding +
    '{' + LineEnding +
    '  vec4 c = texture2D(image_texture, tex_coord_frag) * color_frag;' + LineEnding +
    '  float m = texture2D(mask_texture, mask_frag.xy).a * color_frag.a;' + LineEnding +
    '  if (mask_frag.z > 1.5)' + LineEnding +
    '    c = vec4(c.rgb * m, 0.0);' + LineEnding +
    '  else' + LineEnding +
    '  if (mask_frag.z > 0.5)' + LineEnding +
    '    c.a = m;' + LineEnding +
    '  gl_FragColor = c;' + LineEnding +
    '}';

{ A white image whose alpha is a glyph page's coverage (its alpha, or for an
  opaque gray page its brightness: the painter's DrawImagePart). }
function CoverageImage(const Src: TCastleImage): TRGBAlphaImage;
var
  X, Y, A: Integer;
  P: PVector4Byte;
  D: PVector4Byte;
begin
  Result := TRGBAlphaImage.Create(Src.Width, Src.Height);
  for Y := 0 to Src.Height - 1 do
  begin
    D := Result.PixelPtr(0, Y);
    for X := 0 to Src.Width - 1 do
    begin
      if Src is TRGBAlphaImage then
      begin
        P := TRGBAlphaImage(Src).PixelPtr(X, Y);
        A := P^.W;
        if A = 255 then
          A := Max(P^.X, Max(P^.Y, P^.Z));
      end else
      if Src is TGrayscaleImage then
        A := PByte(TGrayscaleImage(Src).PixelPtr(X, Y))^
      else
        A := 255;
      D^ := Vector4Byte(255, 255, 255, A);
      Inc(D);
    end;
  end;
end;

constructor TD3GuiGLControl.Create(AOwner: TComponent);
begin
  inherited;
  FQuads := TGuiQuadList.Create;
  FTextures := specialize TDictionary<TTextureKey, TTextureEntry>.Create;
  FGiven := specialize TDictionary<TCastleImage, TGLTextureId>.Create;
  FullSize := True;
end;

destructor TD3GuiGLControl.Destroy;
begin
  FreeResources;
  FreeAndNil(FTextures);
  FreeAndNil(FGiven);
  FreeAndNil(FQuads);
  inherited;
end;

class function TD3GuiGLControl.Supported: Boolean;
begin
  Result := not GLFeatures.EnableFixedFunction;
end;

procedure TD3GuiGLControl.SetImageTexture(const Image: TCastleImage; const Texture: TGLTextureId);
begin
  FGiven.AddOrSetValue(Image, Texture);
end;

procedure TD3GuiGLControl.ForgetTextures;
var
  E: TTextureEntry;
  T: TGLTextureId;
begin
  if FTextures = nil then
    Exit;
  for E in FTextures.Values do
  begin
    T := E.Texture;
    FreeTexture(T);
  end;
  FTextures.Clear;
end;

procedure TD3GuiGLControl.FreeResources;
begin
  ForgetTextures;
  FreeAndNil(FTarget);
  FreeTexture(FWhite);
  FreeAndNil(FProgram);
  FreeAndNil(FVao);
  if FVbo <> GLObjectNone then
  begin
    glDeleteBuffer(FVbo);
    FVbo := GLObjectNone;
  end;
  FVboSize := 0;
end;

procedure TD3GuiGLControl.GLContextClose;
begin
  FreeResources;
  inherited;
end;

function TD3GuiGLControl.TextureFor(const Q: TGuiQuad; const Generation: Integer): TGLTextureId;
var
  Key: TTextureKey;
  E: TTextureEntry;
  White: TRGBAlphaImage;
  Wrap2D: TTextureWrap2D;
  Cov: TRGBAlphaImage;
begin
  if Q.Image = nil then
  begin
    if FWhite = GLObjectNone then
    begin
      White := TRGBAlphaImage.Create(1, 1);
      try
        White.Clear(Vector4Byte(255, 255, 255, 255));
        FWhite := LoadGLTexture(White, TextureFilter(minNearest, magNearest), Texture2DClampToEdge);
      finally
        White.Free;
      end;
    end;
    Exit(FWhite);
  end;
  if FGiven.TryGetValue(Q.Image, Result) then
    Exit;
  Key.Image := Q.Image;
  Key.Kind := Q.Kind;
  Key.Wrap := Q.Wrap;
  if FTextures.TryGetValue(Key, E) then
  begin
    if not Q.Volatile or (E.Generation = Generation) then
      Exit(E.Texture);
    FreeTexture(E.Texture);
  end;
  if Q.Kind = gqCoverage then
  begin
    { glyphs made smaller: mipmaps (the painter averages the span) }
    Cov := CoverageImage(Q.Image);
    try
      E.Texture := LoadGLTexture(Cov, TextureFilter(minLinearMipmapLinear, magLinear), Texture2DClampToEdge);
    finally
      Cov.Free;
    end;
  end else
  if Q.Wrap <> gwNone then
  begin
    { a material's stage: filtered like Doom 3's }
    Wrap2D := Texture2DClampToEdge;
    if Q.Wrap = gwRepeat then
    begin
      Wrap2D.Data[0] := GL_REPEAT;
      Wrap2D.Data[1] := GL_REPEAT;
    end else
    if Q.Wrap = gwZero then
    begin
      { its border color is 0, 0, 0, 0 }
      Wrap2D.Data[0] := GL_CLAMP_TO_BORDER;
      Wrap2D.Data[1] := GL_CLAMP_TO_BORDER;
    end;
    E.Texture := LoadGLTexture(Q.Image, TextureFilter(minLinearMipmapLinear, magLinear), Wrap2D);
  end else
    { the painter reads the nearest source pixel }
    E.Texture := LoadGLTexture(Q.Image, TextureFilter(minNearest, magNearest), Texture2DClampToEdge);
  E.Generation := Generation;
  FTextures.AddOrSetValue(Key, E);
  Result := E.Texture;
end;

procedure TD3GuiGLControl.DrawList(const List: TGuiQuadList; const RR: TFloatRectangle);
const
  Corner: array [0..5] of Integer = (0, 1, 2, 0, 2, 3);
var
  SX, SY: Single;
  I, K, N, First: Integer;
  Q: ^TGuiQuad;
  Col: TVector4;
  Tex, BatchTex: TGLTextureId;
  BatchBlend: TGuiBlend;
  Textures: array of TGLTextureId;
  Stride: Integer;
  Masks: array of TGLTextureId;
  BatchMask: TGLTextureId;
  MaskQuad: TGuiQuad;

  procedure Flush(const Last: Integer);
  begin
    if Last <= First then
      Exit;
    glBindTexture(GL_TEXTURE_2D, BatchTex);
    if BatchMask <> GLObjectNone then
    begin
      glActiveTexture(GL_TEXTURE1);
      glBindTexture(GL_TEXTURE_2D, BatchMask);
      glActiveTexture(GL_TEXTURE0);
    end;
    case BatchBlend of
      gbAdd, gbMaskedAdd: RenderContext.BlendingEnable(bsOne, bdOne);
      gbFilter: RenderContext.BlendingEnable(bsZero, bdSrcColor);
      gbInverseFilter: RenderContext.BlendingEnable(bsZero, bdOneMinusSrcColor);
      gbOpaque: RenderContext.BlendingEnable(bsOne, bdZero);
      else RenderContext.BlendingEnable(bsSrcAlpha, bdOneMinusSrcAlpha);
    end;
    glDrawArrays(GL_TRIANGLES, First * 6, (Last - First) * 6);
  end;

begin
  if (List.Count = 0) or FFailed or (List.Width <= 0) or (List.Height <= 0) then
    Exit;
  if FProgram = nil then
  begin
    try
      FProgram := TGLSLProgram.Create;
      FProgram.Name := 'TD3GuiGLControl';
      FProgram.AttachVertexShader(VertexShader);
      FProgram.AttachFragmentShader(FragmentShader);
      FProgram.Link;
    except
      on E: Exception do
      begin
        WritelnWarning('Doom3GuiGL', 'GUI shader failed, the GUI isn''t drawn: %s', [E.Message]);
        FreeAndNil(FProgram);
        FFailed := True;
        Exit;
      end;
    end;
    FVao := TVertexArrayObject.Create(nil);
    FVbo := glCreateBuffer;
  end;

  SX := RR.Width / List.Width;
  SY := RR.Height / List.Height;
  { the vertices (screen pixels, y up) and the quads' textures }
  if Length(FVertices) < List.Count * 6 then
    SetLength(FVertices, List.Count * 6 + 1536);
  SetLength(Textures, List.Count);
  SetLength(Masks, List.Count);
  for I := 0 to List.Count - 1 do
  begin
    Q := @List.Quads[I];
    Col := Q^.Color;
    if Q^.Blend = gbAdd then
      Col := Vector4(Col.X, Col.Y, Col.Z, 0);
    for K := 0 to 5 do
    begin
      N := Corner[K];
      FVertices[I * 6 + K].Position := Vector2(RR.Left + Q^.P[N].X * SX, RR.Bottom + RR.Height - Q^.P[N].Y * SY);
      FVertices[I * 6 + K].TexCoord := Q^.UV[N];
      FVertices[I * 6 + K].Color := Col;
      if Q^.Mask <> nil then
        FVertices[I * 6 + K].Mask := Vector3(Q^.MaskUV[N].X, Q^.MaskUV[N].Y, 1 + Ord(Q^.Blend = gbMaskedAdd))
      else
        FVertices[I * 6 + K].Mask := TVector3.Zero;
    end;
    Textures[I] := TextureFor(Q^, List.Generation);
    Masks[I] := GLObjectNone;
    if Q^.Mask <> nil then
    begin
      MaskQuad := Q^;
      MaskQuad.Image := Q^.Mask;
      MaskQuad.Wrap := Q^.MaskWrap;
      Masks[I] := TextureFor(MaskQuad, List.Generation);
    end;
  end;

  Stride := SizeOf(TVertex);
  RenderContext.CurrentVao := FVao;
  RenderContext.BindBuffer[btArray] := FVbo;
  if FVboSize < Cardinal(List.Count * 6 * Stride) then
  begin
    FVboSize := Length(FVertices) * Stride;
    glBufferData(GL_ARRAY_BUFFER, FVboSize, nil, GL_STREAM_DRAW);
  end;
  glBufferSubData(GL_ARRAY_BUFFER, 0, List.Count * 6 * Stride, @FVertices[0]);
  RenderContext.CurrentProgram := FProgram;
  FProgram.Attribute('vertex').EnableArrayVector2(FVao, Stride, 0);
  FProgram.Attribute('tex_coord').EnableArrayVector2(FVao, Stride, SizeOf(TVector2));
  FProgram.Attribute('color').EnableArrayVector4(FVao, Stride, 2 * SizeOf(TVector2));
  FProgram.Attribute('mask').EnableArrayVector3(FVao, Stride, 2 * SizeOf(TVector2) + SizeOf(TVector4));
  FProgram.Uniform('viewport_size').SetValue(Vector2(RenderContext.Viewport.Width, RenderContext.Viewport.Height));
  FProgram.Uniform('image_texture').SetValue(TGLint(0));
  FProgram.Uniform('mask_texture').SetValue(TGLint(1));
  { (no mask yet: some texture there) }
  glActiveTexture(GL_TEXTURE1);
  glBindTexture(GL_TEXTURE_2D, Textures[0]);
  glActiveTexture(GL_TEXTURE0);

  { runs of quads with one texture and blend mode, in drawing order }
  First := 0;
  BatchTex := Textures[0];
  BatchBlend := List.Quads[0].Blend;
  BatchMask := Masks[0];
  for I := 1 to List.Count - 1 do
  begin
    Tex := Textures[I];
    if (Tex <> BatchTex) or (List.Quads[I].Blend <> BatchBlend) or (Masks[I] <> BatchMask) then
    begin
      Flush(I);
      First := I;
      BatchTex := Tex;
      BatchBlend := List.Quads[I].Blend;
      BatchMask := Masks[I];
    end;
  end;
  Flush(List.Count);
  RenderContext.BlendingDisable;
end;

procedure TD3GuiGLControl.RecordScreen(const Gui: TD3Gui);
var
  R: TFloatRectangle;
begin
  R := RenderRect;
  if (R.Width >= 1) and (R.Height >= 1) then
    RecordGuiQuads(Gui, Round(R.Width), Round(R.Height), FQuads, True);
end;

procedure TD3GuiGLControl.Render;
begin
  inherited;
  DrawList(FQuads, RenderRect);
end;

procedure TD3GuiGLControl.DrawToTexture(const List: TGuiQuadList; const Texture: TGLTextureId; const Size: Integer);
var
  OldViewport: TRectangle;
  OldChannels: TColorChannels;
  OldScissor: Boolean;
begin
  if (FTarget <> nil) and (FTarget.Width <> Cardinal(Size)) then
    FreeAndNil(FTarget);
  if FTarget = nil then
  begin
    FTarget := TGLRenderToTexture.Create(Size, Size);
    FTarget.Buffer := tbColor;
    FTarget.Stencil := False;
    FTarget.SetTexture(Texture, GL_TEXTURE_2D);
    FTarget.GLContextOpen;
  end else
    FTarget.SetTexture(Texture, GL_TEXTURE_2D);
  OldViewport := RenderContext.Viewport;
  OldChannels := RenderContext.ColorChannels;
  OldScissor := glIsEnabled(GL_SCISSOR_TEST) <> GL_FALSE;
  FTarget.RenderBegin;
  try
    RenderContext.Viewport := Rectangle(0, 0, Size, Size);
    RenderContext.ColorChannels := [0, 1, 2];
    RenderContext.DepthTest := False;
    if OldScissor then
      glDisable(GL_SCISSOR_TEST);
    DrawList(List, FloatRectangle(0, 0, Size, Size));
  finally
    FTarget.RenderEnd;
    if OldScissor then
      glEnable(GL_SCISSOR_TEST);
    RenderContext.ColorChannels := OldChannels;
    RenderContext.Viewport := OldViewport;
  end;
  glActiveTexture(GL_TEXTURE0);
  glBindTexture(GL_TEXTURE_2D, Texture);
  if Assigned(glGenerateMipmap) then
    glGenerateMipmap(GL_TEXTURE_2D);
end;

end.
