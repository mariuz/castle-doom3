{
  Copyright 2026 Castle Doom 3 developers.

  This program is free software; you can redistribute it and/or modify it
  under the terms of the GNU General Public License as published by the Free
  Software Foundation; either version 2 of the License, or (at your option)
  any later version.

  Drawing a recorded Doom 3 BFG Flash movie (Doom3Swf's TSwfDrawList) on
  the GPU: Doom 3 BFG's gui shader (the texture times the color plus the
  added color, premultiplied), Flash's blend modes as idSWF maps them and
  its masks in the stencil buffer.
}
unit Doom3SwfGL;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleVectors, CastleUIControls, CastleImages, CastleGLUtils, CastleGLShaders,
  CastleGLImages, CastleRenderContext, CastleRectangles,
  Doom3Swf;

type
  TD3SwfGLControl = class(TCastleUserInterface)
  strict private
    type
      TTextureKey = record
        Image: TCastleImage;
        Kind: TSwfTexKind;
      end;
    var
      FList: TSwfDrawList;
      FProgram: TGLSLProgram;
      FVao: TVertexArrayObject;
      FVbo: TGLBuffer;
      FVboSize: Cardinal;
      FVertices: array of TSwfVertex;
      FTextures: specialize TDictionary<TTextureKey, TGLTextureId>;
      FWhite: TGLTextureId;
      FFailed: Boolean;
    function TextureFor(const D: TSwfDraw): TGLTextureId;
    procedure FreeResources;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure Render; override;
    procedure GLContextClose; override;
    { what is drawn: record into it (TD3Swf.RecordDraws) }
    property List: TSwfDrawList read FList;
    procedure ForgetTextures;
    { an image whose pixels changed (a video frame): its texture made again }
    procedure ForgetImage(const Image: TCastleImage);
    class function Supported: Boolean;
  end;

implementation

uses
  {$ifdef FPC} CastleGL, {$else} OpenGL, OpenGLext, {$endif}
  Math, CastleLog, CastleUtils, CastleRenderOptions, CastleInternalGLUtils,
  Doom3GuiGL;

const
  VertexShader =
    'attribute vec2 vertex;' + LineEnding +
    'attribute vec2 tex_coord;' + LineEnding +
    'attribute vec4 color_mul;' + LineEnding +
    'attribute vec4 color_add;' + LineEnding +
    'uniform vec2 viewport_size;' + LineEnding +
    'varying vec2 tex_coord_frag;' + LineEnding +
    'varying vec4 mul_frag;' + LineEnding +
    'varying vec4 add_frag;' + LineEnding +
    'void main(void)' + LineEnding +
    '{' + LineEnding +
    '  gl_Position = vec4(vertex * 2.0 / viewport_size - vec2(1.0), 0.0, 1.0);' + LineEnding +
    '  tex_coord_frag = tex_coord;' + LineEnding +
    '  mul_frag = color_mul;' + LineEnding +
    '  add_frag = color_add;' + LineEnding +
    '}';
  { Doom 3 BFG's gui.pixel }
  FragmentShader =
    'varying vec2 tex_coord_frag;' + LineEnding +
    'varying vec4 mul_frag;' + LineEnding +
    'varying vec4 add_frag;' + LineEnding +
    'uniform sampler2D image_texture;' + LineEnding +
    'void main(void)' + LineEnding +
    '{' + LineEnding +
    '  vec4 c = texture2D(image_texture, tex_coord_frag) * mul_frag + add_frag;' + LineEnding +
    '  gl_FragColor = vec4(c.rgb * c.a, c.a);' + LineEnding +
    '}';

constructor TD3SwfGLControl.Create(AOwner: TComponent);
begin
  inherited;
  FList := TSwfDrawList.Create;
  FTextures := specialize TDictionary<TTextureKey, TGLTextureId>.Create;
  FullSize := True;
end;

destructor TD3SwfGLControl.Destroy;
begin
  FreeResources;
  FreeAndNil(FTextures);
  FreeAndNil(FList);
  inherited;
end;

class function TD3SwfGLControl.Supported: Boolean;
begin
  Result := not GLFeatures.EnableFixedFunction;
end;

procedure TD3SwfGLControl.ForgetTextures;
var
  T, Tex: TGLTextureId;
begin
  if FTextures = nil then
    Exit;
  for T in FTextures.Values do
  begin
    Tex := T;
    FreeTexture(Tex);
  end;
  FTextures.Clear;
end;

procedure TD3SwfGLControl.ForgetImage(const Image: TCastleImage);
var
  Key: TTextureKey;
  Tex: TGLTextureId;
  K: TSwfTexKind;
begin
  if FTextures = nil then
    Exit;
  Key.Image := Image;
  for K := Low(TSwfTexKind) to High(TSwfTexKind) do
  begin
    Key.Kind := K;
    if FTextures.TryGetValue(Key, Tex) then
    begin
      FreeTexture(Tex);
      FTextures.Remove(Key);
    end;
  end;
end;

procedure TD3SwfGLControl.FreeResources;
begin
  ForgetTextures;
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

procedure TD3SwfGLControl.GLContextClose;
begin
  FreeResources;
  inherited;
end;

function TD3SwfGLControl.TextureFor(const D: TSwfDraw): TGLTextureId;
var
  Key: TTextureKey;
  White, Cov: TRGBAlphaImage;
begin
  if (D.Image = nil) or (D.Kind = stWhite) then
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
  Key.Image := D.Image;
  Key.Kind := D.Kind;
  if FTextures.TryGetValue(Key, Result) then
    Exit;
  if D.Kind = stCoverage then
  begin
    Cov := CoverageImage(D.Image);
    try
      Result := LoadGLTexture(Cov, TextureFilter(minLinearMipmapLinear, magLinear), Texture2DClampToEdge);
    finally
      Cov.Free;
    end;
  end else
    Result := LoadGLTexture(D.Image, TextureFilter(minLinear, magLinear), Texture2DClampToEdge);
  FTextures.Add(Key, Result);
end;

procedure TD3SwfGLControl.Render;
var
  RR: TFloatRectangle;
  SX, SY: Single;
  I, Stride: Integer;
  D: ^TSwfDraw;
  Stencil: Boolean;
begin
  inherited;
  if (FList.VertexCount = 0) or FFailed or (FList.Width <= 0) or (FList.Height <= 0) then
    Exit;
  if FProgram = nil then
  begin
    try
      FProgram := TGLSLProgram.Create;
      FProgram.Name := 'TD3SwfGLControl';
      FProgram.AttachVertexShader(VertexShader);
      FProgram.AttachFragmentShader(FragmentShader);
      FProgram.Link;
    except
      on E: Exception do
      begin
        WritelnWarning('Doom3SwfGL', 'Flash shader failed, nothing is drawn: %s', [E.Message]);
        FreeAndNil(FProgram);
        FFailed := True;
        Exit;
      end;
    end;
    FVao := TVertexArrayObject.Create(nil);
    FVbo := glCreateBuffer;
  end;

  RR := RenderRect;
  SX := RR.Width / FList.Width;
  SY := RR.Height / FList.Height;
  { screen pixels, y up }
  if Length(FVertices) < FList.VertexCount then
    SetLength(FVertices, FList.VertexCount + 1536);
  for I := 0 to FList.VertexCount - 1 do
  begin
    FVertices[I] := FList.Vertices[I];
    FVertices[I].Position := Vector2(RR.Left + FList.Vertices[I].Position.X * SX,
      RR.Bottom + RR.Height - FList.Vertices[I].Position.Y * SY);
  end;
  Stride := SizeOf(TSwfVertex);
  RenderContext.CurrentVao := FVao;
  RenderContext.BindBuffer[btArray] := FVbo;
  if FVboSize < Cardinal(FList.VertexCount * Stride) then
  begin
    FVboSize := Length(FVertices) * Stride;
    glBufferData(GL_ARRAY_BUFFER, FVboSize, nil, GL_STREAM_DRAW);
  end;
  glBufferSubData(GL_ARRAY_BUFFER, 0, FList.VertexCount * Stride, @FVertices[0]);
  RenderContext.CurrentProgram := FProgram;
  FProgram.Attribute('vertex').EnableArrayVector2(FVao, Stride, 0);
  FProgram.Attribute('tex_coord').EnableArrayVector2(FVao, Stride, SizeOf(TVector2));
  FProgram.Attribute('color_mul').EnableArrayVector4(FVao, Stride, 2 * SizeOf(TVector2));
  FProgram.Attribute('color_add').EnableArrayVector4(FVao, Stride, 2 * SizeOf(TVector2) + SizeOf(TVector4));
  FProgram.Uniform('viewport_size').SetValue(Vector2(RenderContext.Viewport.Width, RenderContext.Viewport.Height));
  FProgram.Uniform('image_texture').SetValue(TGLint(0));
  glActiveTexture(GL_TEXTURE0);

  { masks: the stencil from 0 (the 3D view's shadows left values in it) }
  Stencil := FList.HasMasks;
  if Stencil then
  begin
    glClearStencil(0);
    glClear(GL_STENCIL_BUFFER_BIT);
    glEnable(GL_STENCIL_TEST);
  end;
  for I := 0 to FList.DrawCount - 1 do
  begin
    D := @FList.Draws[I];
    if D^.Count = 0 then
      Continue;
    glBindTexture(GL_TEXTURE_2D, TextureFor(D^));
    if Stencil then
    begin
      if D^.Stencil < 0 then
      begin
        glColorMask(GL_FALSE, GL_FALSE, GL_FALSE, GL_FALSE);
        glStencilFunc(GL_ALWAYS, 0, 255);
        if D^.Stencil = -1 then
          glStencilOp(GL_KEEP, GL_KEEP, GL_INCR)
        else
          glStencilOp(GL_KEEP, GL_KEEP, GL_DECR);
      end else
      begin
        glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        glStencilOp(GL_KEEP, GL_KEEP, GL_KEEP);
        if D^.Stencil > 0 then
          glStencilFunc(GL_EQUAL, D^.Stencil, 255)
        else
          glStencilFunc(GL_ALWAYS, 0, 255);
      end;
    end;
    { idSWF::GLStateForRenderState }
    case D^.Blend of
      7, 9:
        begin
          RenderContext.BlendingEnable(bsOne, bdOne);
          glBlendEquation(GL_FUNC_REVERSE_SUBTRACT);
        end;
      8: RenderContext.BlendingEnable(bsOne, bdOne);
      6:
        begin
          RenderContext.BlendingEnable(bsOne, bdOne);
          glBlendEquation(GL_MIN);
        end;
      5:
        begin
          RenderContext.BlendingEnable(bsOne, bdOne);
          glBlendEquation(GL_MAX);
        end;
      4:
        begin
          RenderContext.BlendingEnable(bsDstColor, bdOne);
          glBlendEquation(GL_FUNC_REVERSE_SUBTRACT);
        end;
      3, 13, 14: RenderContext.BlendingEnable(bsDstColor, bdOneMinusSrcAlpha);
      else RenderContext.BlendingEnable(bsOne, bdOneMinusSrcAlpha);
    end;
    glDrawArrays(GL_TRIANGLES, D^.First, D^.Count);
    if D^.Blend in [4, 5, 6, 7, 9] then
      glBlendEquation(GL_FUNC_ADD);
  end;
  if Stencil then
  begin
    glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    glStencilOp(GL_KEEP, GL_KEEP, GL_KEEP);
    glStencilFunc(GL_ALWAYS, 0, 255);
    glDisable(GL_STENCIL_TEST);
  end;
  RenderContext.BlendingDisable;
end;

end.
