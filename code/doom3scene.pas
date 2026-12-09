// The scene class of the map's geometry and models.
unit Doom3Scene;

{$mode objfpc}{$H+}

interface

uses
  Classes, CastleScene, CastleTransform;

var
  { The most lights a shape of the map's scenes is drawn with (env
    CD3_MAX_LIGHTS). Each light adds about 30 uniform registers to the
    shared light effect's program (its images' tiles and texture matrices):
    with 28 or more, the GTX 950's 1024 constant registers ran out, the
    program didn't link and the shape was drawn magenta (phobos1's terrain,
    reached by 30 lights; 15 of the 47 Doom 3 BFG maps had such shapes).
    CGE takes a shape's lights in the order of the scene's lights, not
    the strongest, when there are more. }
  D3MaxLightsPerShape: Cardinal = 24;

type
  { A scene that prepares shadow volume data (the manifold and border edges
    of every shape) only when it casts shadows. CGE's TCastleSceneCore
    prepares it for every scene when the viewport uses shadow volumes,
    which takes long (quadratic in a shape's open edges) for the map's big
    open area geometry, which never casts. }
  TD3Scene = class(TCastleScene)
  public
    constructor Create(AOwner: TComponent); override;
    procedure PrepareResources(const Options: TPrepareResourcesOptions;
      const Params: TPrepareParams); override;
  end;

implementation

uses
  SysUtils;

constructor TD3Scene.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  RenderOptions.MaxLightsPerShape := D3MaxLightsPerShape;
end;

procedure TD3Scene.PrepareResources(const Options: TPrepareResourcesOptions;
  const Params: TPrepareParams);
begin
  if CastShadows then
    inherited PrepareResources(Options, Params)
  else
    inherited PrepareResources(Options - [prShadowVolume], Params);
end;

initialization
  D3MaxLightsPerShape := StrToIntDef(GetEnvironmentVariable('CD3_MAX_LIGHTS'), D3MaxLightsPerShape);
end.
