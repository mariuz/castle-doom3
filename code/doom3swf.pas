{
  Copyright 2026 Castle Doom 3 developers.

  This program is free software; you can redistribute it and/or modify it
  under the terms of the GNU General Public License as published by the Free
  Software Foundation; either version 2 of the License, or (at your option)
  any later version.

  Doom 3 BFG's Flash user interfaces (generated/swf/*.bswf: the HUD, the
  menus, the PDA), after idSWF in the Doom 3 BFG source (neo/swf, GPL v3
  or later; this unit follows its file layout and rules, not its code):

  - the binary .bswf (idSWF::LoadBinary): the main sprite, then the
    dictionary of images (places in the movie's image atlas,
    generated/swf/<name>.bimage), shapes already cut into triangles, sprites,
    fonts (Doom 3 BFG's newfonts by name) and edit texts. A sprite's frames
    are Flash's own control tags (PlaceObject2 / 3, RemoveObject2,
    DoAction) as they are in a .swf.
  - sprite instances with their display lists, played at the movie's frame
    rate (idSWFSpriteInstance: Run, RunTo, RunActions);
  - the ActionScript 2 the BFG files use in their frames (stop, play, go to a
    frame or label, _visible, calls into the game) on a small stack
    machine; functions defined in ActionScript aren't run (logged once);
  - drawing (idSWF::RenderSprite, RenderShape, RenderEditText) recorded
    as triangles (TSwfDrawList) for the GPU (Doom3SwfGL): color = texture
    times the color transform's multiply plus its add, masks by the
    stencil, the screen edge names (_bottomLeft...) placing their sprites
    at the screen's corners.
}
unit Doom3Swf;

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleVectors, CastleImages,
  Doom3Gui;

type
  TSwfMatrix = record
    XX, YY, XY, YX, TX, TY: Single;
  end;

  TSwfCxf = record
    Mul, Add: TVector4;
  end;

  TSwfVec2Array = array of TVector2;
  TSwfWordArray = array of Word;

  TSwfDictKind = (sdNull, sdImage, sdShape, sdMorph, sdSprite, sdFont, sdText, sdEditText);

  TSwfFill = record
    { 0 solid, 1 gradient, 4 bitmap }
    Kind: Byte;
    Color: TVector4;
    Matrix: TSwfMatrix;
    Bitmap: Integer;
    Verts: TSwfVec2Array;
    Indices: TSwfWordArray;
  end;

  TSwfLine = record
    Color: TVector4;
    Verts: TSwfVec2Array;
    Indices: TSwfWordArray;
  end;

  TSwfShape = class
    BoundsTL, BoundsBR: TVector2;
    Fills: array of TSwfFill;
    Lines: array of TSwfLine;
  end;

  TSwfEditText = class
    BoundsTL, BoundsBR: TVector2;
    Flags: Cardinal;
    FontId, FontHeight: Integer;
    Color: TVector4;
    MaxLength, Align: Integer;
    LeftMargin, RightMargin, Indent, Leading: Integer;
    Variable, InitialText: String;
  end;

  TSwfCommand = record
    Tag: Integer;
    Start, Length: Integer;
  end;

  TSwfSprite = class
    FrameCount: Integer;
    { the first command of each frame; FrameOffsets[N] ends frame N }
    FrameOffsets: array of Integer;
    LabelFrames: array of Integer;
    LabelNames: array of String;
    Buffer: array of Byte;
    Commands: array of TSwfCommand;
    InitActions: array of TSwfCommand;
  end;

  TSwfDictEntry = class
    Kind: TSwfDictKind;
    { sdImage: its place in the atlas and the colors' scale (DXT) }
    ImageSize, ImageOffset: array [0..1] of Integer;
    ChannelScale: TVector4;
    ImageMaterial: String;
    Shape: TSwfShape;
    Sprite: TSwfSprite;
    FontName: String;
    Font: TD3FontSize;
    FontTried: Boolean;
    Edit: TSwfEditText;
    destructor Destroy; override;
  end;

  TD3Swf = class;
  TSwfSpriteInstance = class;

  { a sound shader the movie plays (TD3Swf.OnSound) }
  TSwfSoundEvent = procedure(const ShaderName: String) of object;
  { a sprite's onEnterFrame set by the game: called every frame the sprite
    is visible, before its frame's actions }
  TSwfEnterFrameEvent = procedure(const Sprite: TSwfSpriteInstance) of object;

  TSwfTextInstance = class
  strict private
    FShown: String;
    FStartMs, FTypedMs: Int64;
    FTyped: Integer;
  public
    Movie: TD3Swf;
    Edit: TSwfEditText;
    Text: String;
    Color: TVector4;
    Visible: Boolean;
    Stroke: Boolean;
    StrokeStrength, StrokeWeight: Single;
    { SWF_TEXT_RENDER_PARAGRAPH (the new game's intros): the text types
      itself, a character every RenderDelay ms after waiting RenderDelay,
      once TriggerGenerate is set (drawn as spaces until then); Generating
      while it types. SoundClip (a sound shader) plays for each character
      (TD3Swf.OnSound). }
    Paragraph: Boolean;
    RenderDelay: Integer;
    TriggerGenerate, Generating: Boolean;
    SoundClip: String;
    constructor Create(const AMovie: TD3Swf; const AEdit: TSwfEditText);
    { idSWFTextInstance::StartParagraphText / GetParagraphText: the text
      shown at TimeMs (the movie's clock), typing on }
    function ParagraphText(const TimeMs: Int64): String;
    procedure SetText(const S: String);
    procedure SetStrokeInfo(const Use: Boolean; const Strength: Single = 0.75; const Weight: Single = 1.75);
    { idSWFTextInstance::GetTextLength: the width of one line, movie pixels }
    function TextLength: Single;
    { idSWFTextInstance::CalcNumLines: the lines in the field }
    function LineCount: Integer;
  end;

  TSwfDisplay = class
    Depth, CharacterId, ClipDepth, BlendMode: Integer;
    Matrix: TSwfMatrix;
    Cxf: TSwfCxf;
    Ratio: Single;
    Name: String;
    Sprite: TSwfSpriteInstance;
    Text: TSwfTextInstance;
    destructor Destroy; override;
  end;

  TSwfDisplayList = specialize TObjectList<TSwfDisplay>;

  TSwfSpriteInstance = class
  strict private
    FActions: array of TSwfCommand;
    FActionCount: Integer;
    procedure PlaceObject(const Data: PByte; const Len: Integer; const Version3: Boolean);
    procedure FreeDisplayList;
  public
    Movie: TD3Swf;
    Def: TSwfSprite;
    Parent: TSwfSpriteInstance;
    Depth: Integer;
    Name: String;
    CurrentFrame: Integer;
    Playing, Visible: Boolean;
    Display: TSwfDisplayList;
    { SetMaterial: the shapes in it drawn with this image }
    MaterialImage: TCastleImage;
    MaterialWidth, MaterialHeight: Integer;
    { the game handles mouse events on it (onPress / onRelease /
      onRollOver / onRollOut in idSWF): TD3Swf.HitTest returns it }
    MouseTarget: Boolean;
    { the game's object behind it (a widget), for the game's own use }
    Tag: TObject;
    OnEnterFrame: TSwfEnterFrameEvent;
    constructor Create(const AMovie: TD3Swf; const ADef: TSwfSprite;
      const AParent: TSwfSpriteInstance; const ADepth: Integer);
    destructor Destroy; override;
    function FindDisplay(const ADepth: Integer): TSwfDisplay;
    function AddDisplay(const ADepth, ACharacterId: Integer): TSwfDisplay;
    procedure RemoveDisplay(const ADepth: Integer);
    procedure RunTo(TargetFrame: Integer);
    procedure Run;
    procedure RunActions;
    procedure Play;
    procedure Stop;
    { gotoAndPlay / gotoAndStop by a label or a frame number (1 = first) }
    function FindFrame(const LabelName: String): Integer;
    procedure PlayFrame(const Frame: String); overload;
    procedure PlayFrame(const Frame: Integer); overload;
    procedure StopFrame(const Frame: String); overload;
    procedure StopFrame(const Frame: Integer); overload;
    procedure SetVisible(const Value: Boolean);
    { this sprite's entry in its parent's display list (nil at the root) }
    function Entry: TSwfDisplay;
    procedure SetXPos(const X: Single);
    procedure SetYPos(const Y: Single);
    { idSWFSpriteInstance::SetScale's x part: Scale 1 is 100%, the rotation
      kept }
    procedure SetXScale(const Scale: Single);
    procedure SetAlpha(const A: Single);
    { the shapes drawn with an image file (nil: their own fills) }
    procedure SetMaterial(const Image: TCastleImage);
    { a child by its name (case ignored), nil when missing }
    function ChildSprite(const AName: String): TSwfSpriteInstance;
    function ChildText(const AName: String): TSwfTextInstance;
    { GetNestedSprite / GetNestedText: a path of child names }
    function Nested(const Path: array of String): TSwfSpriteInstance;
    function NestedText(const Path: array of String): TSwfTextInstance;
    { the named sprites and texts under it (frame, visible, playing), a
      line each, down to MaxDepth }
    procedure Describe(const Lines: TStrings; const Indent: String; const MaxDepth: Integer);
  end;

  TSwfValueKind = (svUndefined, svNull, svBool, svNumber, svString, svSprite, svText);

  TSwfValue = record
    Kind: TSwfValueKind;
    Num: Double;
    Str: String;
    Obj: TObject;
  end;

  TSwfValueArray = array of TSwfValue;

  { a function of the game the movie calls (toggleNewNotification...) }
  TSwfNative = procedure(const Movie: TD3Swf; const Args: TSwfValueArray) of object;

  TSwfTexKind = (stWhite, stImage, stCoverage);

  TSwfVertex = packed record
    Position, TexCoord: TVector2;
    Mul, Add: TVector4;
  end;

  { stencil: 0 none, N > 0 drawn where N masks are, -1 a mask adds, -2 a
    mask is taken away }
  TSwfDraw = record
    Image: TCastleImage;
    Kind: TSwfTexKind;
    Blend: Integer;
    Stencil: Integer;
    First, Count: Integer;
  end;

  { What a record draws: triangles in screen pixels (y down), runs of one
    image, blend and stencil state. }
  TSwfDrawList = class
  public
    Vertices: array of TSwfVertex;
    VertexCount: Integer;
    Draws: array of TSwfDraw;
    DrawCount: Integer;
    Width, Height: Integer;
    HasMasks: Boolean;
    procedure Clear;
    { a new run (or the last one, when its state is the same) }
    procedure Begin_(const Image: TCastleImage; const Kind: TSwfTexKind;
      const Blend, Stencil: Integer);
    procedure AddVertex(const P, UV: TVector2; const Mul, Add: TVector4);
  end;

  TD3Swf = class
  strict private
    FDict: specialize TObjectList<TSwfDictEntry>;
    FMain: TSwfSprite;
    FRoot: TSwfSpriteInstance;
    FFrameWidth, FFrameHeight: Single;
    FFrameRate: Single;
    FAtlas: TCastleImage;
    FAtlasTried: Boolean;
    FPath: String;
    FTime: Double;
    FNatives: specialize TDictionary<String, TSwfNative>;
    FGlobals: TStringList;
    FWarned: TStringList;
    FWhite: TCastleImage;
    { recording }
    FList: TSwfDrawList;
    FSysWidth, FSysHeight: Single;
    FClock: Double;
    FOnSound: TSwfSoundEvent;
    function ReadSprite(const S: TStream): TSwfSprite;
    procedure RecordSprite(const Inst: TSwfSpriteInstance; const M: TSwfMatrix;
      const Cxf: TSwfCxf; const Blend, Masks: Integer;
      const MatImage: TCastleImage; const MatW, MatH: Integer);
    procedure RecordShape(const Shape: TSwfShape; const M: TSwfMatrix;
      const Cxf: TSwfCxf; const Blend, Stencil: Integer;
      const MatImage: TCastleImage; const MatW, MatH: Integer);
    procedure RecordEditText(const T: TSwfTextInstance; const M: TSwfMatrix;
      const Cxf: TSwfCxf; const Blend, Stencil: Integer);
    procedure RecordQuad(const M: TSwfMatrix; const X0, Y0, X1, Y1, S0, T0, S1, T1: Single;
      const Color: TVector4);
    function Atlas: TCastleImage;
    function EdgeMatrix(const D: TSwfDisplay; const M, Placed: TSwfMatrix): TSwfMatrix;
    function HitSprite(const Inst: TSwfSpriteInstance; const M: TSwfMatrix;
      const X, Y: Single; ParentTarget: TSwfSpriteInstance): TSwfSpriteInstance;
  public
    constructor Create;
    destructor Destroy; override;
    { generated/swf/<name>.bswf of the data; False when missing or bad }
    function Load(const Path: String): Boolean;
    function LoadFromStream(const S: TStream): Boolean;
    function Entry(const Id: Integer): TSwfDictEntry;
    function Font(const Id: Integer): TD3FontSize;
    { a sprite of the root by a path of names (GetNestedSprite) }
    function Nested(const Path: array of String): TSwfSpriteInstance;
    function NestedText(const Path: array of String): TSwfTextInstance;
    { run the frames due in Seconds (at most 10 at once, idSWF::Render) }
    procedure Update(const Seconds: Single);
    { idSWF::Activate: the main sprite from its first frame again }
    procedure Restart;
    { the movie on a screen of Width x Height pixels }
    procedure RecordDraws(const Width, Height: Integer; const List: TSwfDrawList;
      const Append: Boolean = False);
    { idSWF::HitTest: the mouse target sprite (MouseTarget) under the point
      X, Y (pixels from the top left of a screen of Width x Height, as
      RecordDraws draws it): the last one hit in drawing order, nil when none }
    function HitTest(const X, Y: Single; const Width, Height: Integer): TSwfSpriteInstance;
    { the screen point X, Y in the movie's own coordinates }
    function ScreenToMovie(const X, Y: Single; const Width, Height: Integer): TVector2;
    procedure SetNative(const AName: String; const F: TSwfNative);
    { idSWF::PlaySound: OnSound when set }
    procedure PlaySound(const ShaderName: String);
    property OnSound: TSwfSoundEvent read FOnSound write FOnSound;
    { the seconds Update has run the movie (typing texts go by it) }
    property Clock: Double read FClock;
  public
    { what a native function returns to the script (undefined unless it
      sets it) }
    NativeResult: TSwfValue;
  public
    { run ActionScript bytes with This as the target (DoAction) }
    procedure RunScript(const This: TSwfSpriteInstance; const Data: PByte; const Len: Integer);
    { a warning logged once per key }
    procedure WarnOnce(const Key, Msg: String);
    property Root: TSwfSpriteInstance read FRoot;
    property FrameWidth: Single read FFrameWidth;
    property FrameHeight: Single read FFrameHeight;
    property FrameRate: Single read FFrameRate;
    property Path: String read FPath;
    function DictCount: Integer;
  end;

function SwfIdentity: TSwfMatrix;
function SwfMultiply(const A, B: TSwfMatrix): TSwfMatrix;
function SwfTransform(const M: TSwfMatrix; const X, Y: Single): TVector2;
function SwfInverse(const M: TSwfMatrix): TSwfMatrix;
function SwfCxfIdentity: TSwfCxf;
function SwfCxfMultiply(const A, B: TSwfCxf): TSwfCxf;
{ the image of a material (its stage or diffuse image), nil if none }
function SwfMaterialImage(const MaterialName: String): TCastleImage;
function SwfValNum(const N: Double): TSwfValue;

implementation

uses
  Math, StrUtils,
  CastleLog, CastleUtils,
  Doom3Files, Doom3Images, Doom3Decls;

const
  BswfMagic = $42535710;
  TagEnd = 0;
  TagShowFrame = 1;
  TagDoAction = 12;
  TagPlaceObject2 = 26;
  TagRemoveObject2 = 28;
  TagPlaceObject3 = 70;
  TitleSafe = 0.005;
  AlphaEpsilon = 0.001;
  StrokeGlyphSpacer = 1.5;
  EtWordWrap = 1;
  EtMultiline = 2;
  EtAutosize = 16;

procedure SwfBreakLines(const Font: TD3FontSize; const Txt: String; const Flags: Cardinal;
  const GlyphScale: Single; const Stroke: Boolean; const StrokeWeight: Single;
  const BoundsL, BoundsR: Single; const MaxLines: Integer; const Lines: TStrings); forward;

{ Math ---------------------------------------------------------------------- }

function SwfIdentity: TSwfMatrix;
begin
  Result.XX := 1;
  Result.YY := 1;
  Result.XY := 0;
  Result.YX := 0;
  Result.TX := 0;
  Result.TY := 0;
end;

{ swfMatrix_t::Multiply: A then B }
function SwfMultiply(const A, B: TSwfMatrix): TSwfMatrix;
begin
  Result.XX := A.XX * B.XX + A.YX * B.XY;
  Result.YX := A.XX * B.YX + A.YX * B.YY;
  Result.XY := A.XY * B.XX + A.YY * B.XY;
  Result.YY := A.XY * B.YX + A.YY * B.YY;
  Result.TX := A.TX * B.XX + A.TY * B.XY + B.TX;
  Result.TY := A.TX * B.YX + A.TY * B.YY + B.TY;
end;

function SwfTransform(const M: TSwfMatrix; const X, Y: Single): TVector2;
begin
  Result := Vector2(X * M.XX + Y * M.XY + M.TX, Y * M.YY + X * M.YX + M.TY);
end;

{ swfMatrix_t::Inverse: the linear part only (no translation, like idSWF) }
function SwfInverse(const M: TSwfMatrix): TSwfMatrix;
var
  Det, Inv: Single;
begin
  Det := M.XX * M.YY - M.YX * M.XY;
  if Abs(Det) < 1e-30 then
    Exit(M);
  Inv := 1 / Det;
  Result := SwfIdentity;
  Result.XX := Inv * M.YY;
  Result.YX := Inv * -M.YX;
  Result.XY := Inv * -M.XY;
  Result.YY := Inv * M.XX;
end;

function SwfCxfIdentity: TSwfCxf;
begin
  Result.Mul := Vector4(1, 1, 1, 1);
  Result.Add := Vector4(0, 0, 0, 0);
end;

{ swfColorXform_t::Multiply: A then B }
function SwfCxfMultiply(const A, B: TSwfCxf): TSwfCxf;
begin
  Result.Mul := A.Mul * B.Mul;
  Result.Add := A.Add * B.Mul + B.Add;
end;

var
  MaterialImages: specialize TDictionary<String, TCastleImage>;

function SwfMaterialImage(const MaterialName: String): TCastleImage;
var
  M: TD3Material;
  ImageName, F: String;
begin
  Result := nil;
  if MaterialName = '' then
    Exit;
  if MaterialImages.TryGetValue(LowerCase(MaterialName), Result) then
    Exit;
  ImageName := MaterialName;
  M := Decls.Material(MaterialName);
  if M <> nil then
  begin
    if M.StageImage <> '' then
      ImageName := M.StageImage
    else
    if M.DiffuseImage <> '' then
      ImageName := M.DiffuseImage;
  end;
  F := FindImageFile(ImageName, False);
  if F <> '' then
  try
    Result := GuiSourceImage(F);
  except
    on E: Exception do
      WritelnWarning('Doom3Swf', 'Cannot load the image of "%s": %s', [MaterialName, E.Message]);
  end;
  MaterialImages.AddOrSetValue(LowerCase(MaterialName), Result);
end;

{ Reading -------------------------------------------------------------------- }

type
  { Flash's bits: most significant first }
  TSwfBits = record
    P: PByte;
    Bit: Integer;
    Cur: Integer;
    function U(const N: Integer): Cardinal;
    function S(const N: Integer): Integer;
  end;

function TSwfBits.U(const N: Integer): Cardinal;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to N do
  begin
    if Bit = 0 then
    begin
      Cur := P^;
      Inc(P);
      Bit := 8;
    end;
    Dec(Bit);
    Result := (Result shl 1) or Cardinal((Cur shr Bit) and 1);
  end;
end;

function TSwfBits.S(const N: Integer): Integer;
var
  V: Cardinal;
begin
  if N = 0 then
    Exit(0);
  V := U(N);
  if (V and (Cardinal(1) shl (N - 1))) <> 0 then
    Result := Integer(V) - Integer(Cardinal(1) shl N)
  else
    Result := Integer(V);
end;

function ReadU32BE(const S: TStream): Cardinal;
var
  B: array [0..3] of Byte;
begin
  S.ReadBuffer(B, 4);
  Result := (Cardinal(B[0]) shl 24) or (Cardinal(B[1]) shl 16) or (Cardinal(B[2]) shl 8) or B[3];
end;

function ReadI32BE(const S: TStream): Integer;
begin
  Result := Integer(ReadU32BE(S));
end;

function ReadU16BE(const S: TStream): Word;
var
  B: array [0..1] of Byte;
begin
  S.ReadBuffer(B, 2);
  Result := (Word(B[0]) shl 8) or B[1];
end;

function ReadI16BE(const S: TStream): SmallInt;
begin
  Result := SmallInt(ReadU16BE(S));
end;

function ReadU8(const S: TStream): Byte;
begin
  S.ReadBuffer(Result, 1);
end;

function ReadFloatBE(const S: TStream): Single;
var
  C: Cardinal;
begin
  C := ReadU32BE(S);
  Move(C, Result, 4);
end;

function ReadVec2BE(const S: TStream): TVector2;
begin
  Result.X := ReadFloatBE(S);
  Result.Y := ReadFloatBE(S);
end;

{ idFile::ReadString: a little endian length, then the bytes }
function ReadStr(const S: TStream): String;
var
  B: array [0..3] of Byte;
  N: Integer;
begin
  S.ReadBuffer(B, 4);
  N := Integer(Cardinal(B[0]) or (Cardinal(B[1]) shl 8) or (Cardinal(B[2]) shl 16) or (Cardinal(B[3]) shl 24));
  if (N < 0) or (N > S.Size - S.Position) then
    raise Exception.CreateFmt('Bad string length %d', [N]);
  SetLength(Result, N);
  if N > 0 then
    S.ReadBuffer(Result[1], N);
end;

function ReadColor(const S: TStream): TVector4;
var
  B: array [0..3] of Byte;
begin
  S.ReadBuffer(B, 4);
  Result := Vector4(B[0] / 255, B[1] / 255, B[2] / 255, B[3] / 255);
end;

function ReadMatrixBE(const S: TStream): TSwfMatrix;
begin
  { swfMatrix_t's order: xx, yy, xy, yx, tx, ty }
  Result.XX := ReadFloatBE(S);
  Result.YY := ReadFloatBE(S);
  Result.XY := ReadFloatBE(S);
  Result.YX := ReadFloatBE(S);
  Result.TX := ReadFloatBE(S);
  Result.TY := ReadFloatBE(S);
end;

destructor TSwfDictEntry.Destroy;
begin
  FreeAndNil(Shape);
  FreeAndNil(Sprite);
  FreeAndNil(Edit);
  inherited;
end;

{ TSwfDrawList --------------------------------------------------------------- }

procedure TSwfDrawList.Clear;
begin
  VertexCount := 0;
  DrawCount := 0;
  HasMasks := False;
end;

procedure TSwfDrawList.Begin_(const Image: TCastleImage; const Kind: TSwfTexKind;
  const Blend, Stencil: Integer);
begin
  if Stencil <> 0 then
    HasMasks := True;
  if (DrawCount > 0) and (Draws[DrawCount - 1].Image = Image) and (Draws[DrawCount - 1].Kind = Kind) and
     (Draws[DrawCount - 1].Blend = Blend) and (Draws[DrawCount - 1].Stencil = Stencil) then
    Exit;
  if DrawCount >= Length(Draws) then
    SetLength(Draws, DrawCount * 2 + 64);
  Draws[DrawCount].Image := Image;
  Draws[DrawCount].Kind := Kind;
  Draws[DrawCount].Blend := Blend;
  Draws[DrawCount].Stencil := Stencil;
  Draws[DrawCount].First := VertexCount;
  Draws[DrawCount].Count := 0;
  Inc(DrawCount);
end;

procedure TSwfDrawList.AddVertex(const P, UV: TVector2; const Mul, Add: TVector4);
begin
  if VertexCount >= Length(Vertices) then
    SetLength(Vertices, VertexCount * 2 + 1536);
  Vertices[VertexCount].Position := P;
  Vertices[VertexCount].TexCoord := UV;
  Vertices[VertexCount].Mul := Mul;
  Vertices[VertexCount].Add := Add;
  Inc(VertexCount);
  Inc(Draws[DrawCount - 1].Count);
end;

{ TSwfTextInstance ----------------------------------------------------------- }

constructor TSwfTextInstance.Create(const AMovie: TD3Swf; const AEdit: TSwfEditText);
begin
  inherited Create;
  Movie := AMovie;
  Edit := AEdit;
  Text := D3LangString(AEdit.InitialText);
  Color := AEdit.Color;
  Visible := True;
  { swf_textRndLetterDelay }
  RenderDelay := 100;
end;

function TSwfTextInstance.ParagraphText(const TimeMs: Int64): String;
var
  Full: String;
begin
  Full := D3LangString(Text);
  if TriggerGenerate then
  begin
    { StartParagraphText: all spaces, then a character at a time }
    TriggerGenerate := False;
    Generating := True;
    FStartMs := TimeMs;
    FTypedMs := TimeMs;
    FTyped := 0;
    FShown := StringOfChar(' ', Length(Full));
    Exit(' ');
  end;
  { not started yet or done: the whole text, like idSWF }
  if not Generating then
    Exit(Full);
  if TimeMs - FStartMs < RenderDelay then
    Exit(' ');
  if TimeMs - FTypedMs >= RenderDelay then
  begin
    FTypedMs := TimeMs;
    if FTyped >= Length(Full) then
    begin
      Generating := False;
      FShown := Full;
      Exit(Full);
    end;
    { characters past the first byte of an UTF-8 one come with it }
    repeat
      Inc(FTyped);
      FShown[FTyped] := Full[FTyped];
    until (FTyped >= Length(Full)) or ((Ord(Full[FTyped + 1]) and $C0) <> $80);
    if SoundClip <> '' then
      Movie.PlaySound(SoundClip);
  end;
  Result := FShown;
end;

function TSwfTextInstance.LineCount: Integer;
var
  Font: TD3FontSize;
  GlyphScale: Single;
  Lines: TStringList;
  Txt: String;
begin
  Txt := D3LangString(Text);
  if Txt = '' then
    Exit(0);
  Font := Movie.Font(Edit.FontId);
  if Font = nil then
    Exit(1);
  GlyphScale := Edit.FontHeight / 20 / 48;
  Lines := TStringList.Create;
  try
    SwfBreakLines(Font, Txt, Edit.Flags, GlyphScale, Stroke, StrokeWeight,
      Edit.BoundsTL.X + Edit.LeftMargin / 20, Edit.BoundsBR.X - Edit.RightMargin / 20,
      MaxInt, Lines);
    Result := Lines.Count;
  finally
    Lines.Free;
  end;
end;

procedure TSwfTextInstance.SetText(const S: String);
begin
  Text := S;
end;

procedure TSwfTextInstance.SetStrokeInfo(const Use: Boolean; const Strength: Single; const Weight: Single);
begin
  Stroke := Use;
  if Use then
  begin
    StrokeStrength := Strength;
    StrokeWeight := Weight;
  end;
end;

function TSwfTextInstance.TextLength: Single;
var
  Font: TD3FontSize;
  GlyphScale: Single;
  S: String;
  I: Integer;
begin
  Result := 0;
  Font := Movie.Font(Edit.FontId);
  if Font = nil then
    Exit;
  GlyphScale := Edit.FontHeight / 20 / 48;
  S := D3LangString(Text);
  for I := 1 to Length(S) do
  begin
    Result := Result + Font.Glyphs[Ord(S[I])].XSkip * GlyphScale;
    if Stroke then
      Result := Result + StrokeGlyphSpacer * StrokeWeight * GlyphScale;
  end;
  { idSWFTextInstance::GetTextLength: from the field's left edge }
  Result := Result + Edit.LeftMargin / 20;
end;

{ TSwfDisplay ---------------------------------------------------------------- }

destructor TSwfDisplay.Destroy;
begin
  FreeAndNil(Sprite);
  FreeAndNil(Text);
  inherited;
end;

{ TSwfSpriteInstance --------------------------------------------------------- }

constructor TSwfSpriteInstance.Create(const AMovie: TD3Swf; const ADef: TSwfSprite;
  const AParent: TSwfSpriteInstance; const ADepth: Integer);
var
  I: Integer;
begin
  inherited Create;
  Movie := AMovie;
  Def := ADef;
  Parent := AParent;
  Depth := ADepth;
  Visible := True;
  Display := TSwfDisplayList.Create(True);
  for I := 0 to High(Def.InitActions) do
    Movie.RunScript(Self, @Def.Buffer[Def.InitActions[I].Start], Def.InitActions[I].Length);
  Play;
end;

destructor TSwfSpriteInstance.Destroy;
begin
  FreeAndNil(Display);
  inherited;
end;

procedure TSwfSpriteInstance.FreeDisplayList;
begin
  Display.Clear;
  CurrentFrame := 0;
end;

function TSwfSpriteInstance.FindDisplay(const ADepth: Integer): TSwfDisplay;
var
  Lo, Hi, Mid: Integer;
begin
  Lo := 0;
  Hi := Display.Count - 1;
  while Lo <= Hi do
  begin
    Mid := (Lo + Hi) div 2;
    if Display[Mid].Depth = ADepth then
      Exit(Display[Mid]);
    if Display[Mid].Depth < ADepth then
      Lo := Mid + 1
    else
      Hi := Mid - 1;
  end;
  Result := nil;
end;

function TSwfSpriteInstance.AddDisplay(const ADepth, ACharacterId: Integer): TSwfDisplay;
var
  I: Integer;
  E: TSwfDictEntry;
begin
  I := 0;
  while I < Display.Count do
  begin
    if Display[I].Depth = ADepth then
      Exit(nil);
    if Display[I].Depth > ADepth then
      Break;
    Inc(I);
  end;
  Result := TSwfDisplay.Create;
  Result.Depth := ADepth;
  Result.CharacterId := ACharacterId;
  Result.Matrix := SwfIdentity;
  Result.Cxf := SwfCxfIdentity;
  Display.Insert(I, Result);
  E := Movie.Entry(ACharacterId);
  if E <> nil then
  begin
    if E.Kind = sdSprite then
    begin
      Result.Sprite := TSwfSpriteInstance.Create(Movie, E.Sprite, Self, ADepth);
      Result.Sprite.RunTo(1);
    end else
    if E.Kind = sdEditText then
      Result.Text := TSwfTextInstance.Create(Movie, E.Edit);
  end;
end;

procedure TSwfSpriteInstance.RemoveDisplay(const ADepth: Integer);
var
  D: TSwfDisplay;
begin
  D := FindDisplay(ADepth);
  if D <> nil then
    Display.Remove(D);
end;

procedure TSwfSpriteInstance.PlaceObject(const Data: PByte; const Len: Integer; const Version3: Boolean);
const
  HasClipActions = $80;
  HasClipDepth = $40;
  HasName = $20;
  HasRatio = $10;
  HasCxf = $08;
  HasMatrix = $04;
  HasCharacter = $02;
  Move_ = $01;
  HasImage = $10;
  HasClassName = $08;
  HasBlendMode = $02;
  HasFilterList = $01;
var
  P, PEnd: PByte;
  Flags, Flags2: Byte;
  ADepth, CharId, NBits, I: Integer;
  D: TSwfDisplay;
  E: TSwfDictEntry;
  Bits: TSwfBits;
  XX, YY, RX, RY: Integer;
  M, A: array [0..3] of Integer;
  HasAdd, HasMul: Boolean;
  S: String;

  function ReadCStr: String;
  var
    Start: PByte;
  begin
    Start := P;
    while (P < PEnd) and (P^ <> 0) do
      Inc(P);
    SetString(Result, PChar(Start), P - Start);
    if P < PEnd then
      Inc(P);
  end;

begin
  P := Data;
  PEnd := Data + Len;
  Flags := P^;
  Inc(P);
  Flags2 := 0;
  if Version3 then
  begin
    Flags2 := P^;
    Inc(P);
  end;
  ADepth := P^ or (Integer(P[1]) shl 8);
  Inc(P, 2);
  if Version3 and (((Flags2 and HasClassName) <> 0) or
     (((Flags2 and HasImage) <> 0) and ((Flags and HasCharacter) <> 0))) then
    ReadCStr;
  CharId := -1;
  if (Flags and HasCharacter) <> 0 then
  begin
    CharId := P^ or (Integer(P[1]) shl 8);
    Inc(P, 2);
  end;
  if (Flags and Move_) <> 0 then
  begin
    D := FindDisplay(ADepth);
    if D = nil then
      Exit;
    if CharId >= 0 then
    begin
      { shapes may become other shapes, sprites and texts never change }
      if (D.Sprite <> nil) or (D.Text <> nil) then
        Exit;
      E := Movie.Entry(CharId);
      if (E <> nil) and (E.Kind in [sdSprite, sdEditText]) then
        Exit;
      D.CharacterId := CharId;
    end;
  end else
  begin
    if CharId < 0 then
      Exit;
    D := AddDisplay(ADepth, CharId);
    if D = nil then
      Exit;
  end;
  if (Flags and HasMatrix) <> 0 then
  begin
    Bits.P := P;
    Bits.Bit := 0;
    if Bits.U(1) <> 0 then
    begin
      NBits := Bits.U(5);
      XX := Bits.S(NBits);
      YY := Bits.S(NBits);
    end else
    begin
      XX := 65536;
      YY := 65536;
    end;
    if Bits.U(1) <> 0 then
    begin
      NBits := Bits.U(5);
      RY := Bits.S(NBits);
      RX := Bits.S(NBits);
    end else
    begin
      RY := 0;
      RX := 0;
    end;
    NBits := Bits.U(5);
    D.Matrix.TX := Bits.S(NBits) / 20;
    D.Matrix.TY := Bits.S(NBits) / 20;
    D.Matrix.XX := XX / 65536;
    D.Matrix.YY := YY / 65536;
    D.Matrix.YX := RY / 65536;
    D.Matrix.XY := RX / 65536;
    P := Bits.P;
  end;
  if (Flags and HasCxf) <> 0 then
  begin
    Bits.P := P;
    Bits.Bit := 0;
    HasAdd := Bits.U(1) <> 0;
    HasMul := Bits.U(1) <> 0;
    NBits := Bits.U(4);
    for I := 0 to 3 do
      if HasMul then
        M[I] := Bits.S(NBits)
      else
        M[I] := 256;
    for I := 0 to 3 do
      if HasAdd then
        A[I] := Bits.S(NBits)
      else
        A[I] := 0;
    D.Cxf.Mul := Vector4(M[0] / 256, M[1] / 256, M[2] / 256, M[3] / 256);
    D.Cxf.Add := Vector4(A[0] / 256, A[1] / 256, A[2] / 256, A[3] / 256);
    P := Bits.P;
  end;
  if (Flags and HasRatio) <> 0 then
  begin
    D.Ratio := (P^ or (Integer(P[1]) shl 8)) / 65535;
    Inc(P, 2);
  end;
  if (Flags and HasName) <> 0 then
  begin
    S := ReadCStr;
    D.Name := S;
    if D.Sprite <> nil then
      D.Sprite.Name := S;
  end;
  if (Flags and HasClipDepth) <> 0 then
  begin
    D.ClipDepth := P^ or (Integer(P[1]) shl 8);
    Inc(P, 2);
  end;
  if Version3 then
  begin
    if (Flags2 and HasFilterList) <> 0 then
      Exit;
    if (Flags2 and HasBlendMode) <> 0 then
    begin
      D.BlendMode := P^;
      Inc(P);
    end;
  end;
end;

procedure TSwfSpriteInstance.RunTo(TargetFrame: Integer);
var
  C, FirstAction: Integer;
  Cmd: TSwfCommand;
begin
  if TargetFrame = CurrentFrame then
    Exit;
  if TargetFrame < CurrentFrame then
    FreeDisplayList;
  if TargetFrame < 1 then
    Exit;
  if TargetFrame > Length(Def.FrameOffsets) - 1 then
    TargetFrame := Length(Def.FrameOffsets) - 1;
  if TargetFrame < 1 then
    Exit;
  FirstAction := Def.FrameOffsets[TargetFrame - 1];
  for C := Def.FrameOffsets[CurrentFrame] to Def.FrameOffsets[TargetFrame] - 1 do
  begin
    Cmd := Def.Commands[C];
    case Cmd.Tag of
      TagPlaceObject2: PlaceObject(@Def.Buffer[Cmd.Start], Cmd.Length, False);
      TagPlaceObject3: PlaceObject(@Def.Buffer[Cmd.Start], Cmd.Length, True);
      TagRemoveObject2:
        if Cmd.Length >= 2 then
          RemoveDisplay(Def.Buffer[Cmd.Start] or (Integer(Def.Buffer[Cmd.Start + 1]) shl 8));
      TagDoAction:
        { only the target frame's actions (skipping frames runs their
          display changes, not their scripts) }
        if C >= FirstAction then
        begin
          if FActionCount >= Length(FActions) then
            SetLength(FActions, FActionCount * 2 + 4);
          FActions[FActionCount] := Cmd;
          Inc(FActionCount);
        end;
    end;
  end;
  CurrentFrame := TargetFrame;
end;

procedure TSwfSpriteInstance.Run;
var
  I: Integer;
begin
  if not Visible then
    Exit;
  I := 0;
  while I < Display.Count do
  begin
    if Display[I].Sprite <> nil then
      Display[I].Sprite.Run;
    Inc(I);
  end;
  if Playing then
  begin
    if CurrentFrame = Def.FrameCount then
    begin
      if Def.FrameCount > 1 then
      begin
        FreeDisplayList;
        RunTo(1);
      end;
    end else
      RunTo(CurrentFrame + 1);
  end;
end;

procedure TSwfSpriteInstance.RunActions;
var
  I, N: Integer;
  Pending: array of TSwfCommand;
begin
  if not Visible then
  begin
    FActionCount := 0;
    Exit;
  end;
  if Assigned(OnEnterFrame) then
    OnEnterFrame(Self);
  { a script may queue more (gotoAndPlay of itself): run what was there }
  N := FActionCount;
  if N > 0 then
  begin
    Pending := Copy(FActions, 0, N);
    FActionCount := 0;
    for I := 0 to N - 1 do
      Movie.RunScript(Self, @Def.Buffer[Pending[I].Start], Pending[I].Length);
  end;
  I := 0;
  while I < Display.Count do
  begin
    if Display[I].Sprite <> nil then
      Display[I].Sprite.RunActions;
    Inc(I);
  end;
end;

procedure TSwfSpriteInstance.Play;
begin
  Playing := True;
end;

procedure TSwfSpriteInstance.Stop;
begin
  Playing := False;
end;

function TSwfSpriteInstance.FindFrame(const LabelName: String): Integer;
var
  I: Integer;
begin
  Result := StrToIntDef(LabelName, 0);
  if Result > 0 then
    Exit;
  for I := 0 to High(Def.LabelNames) do
    if SameText(Def.LabelNames[I], LabelName) then
      Exit(Def.LabelFrames[I]);
  Movie.WarnOnce('frame ' + LabelName + ' ' + Name, Format('No frame "%s" in sprite "%s"', [LabelName, Name]));
  Result := CurrentFrame;
end;

procedure TSwfSpriteInstance.PlayFrame(const Frame: String);
begin
  FActionCount := 0;
  RunTo(FindFrame(Frame));
  Play;
end;

procedure TSwfSpriteInstance.PlayFrame(const Frame: Integer);
begin
  PlayFrame(IntToStr(Frame));
end;

procedure TSwfSpriteInstance.StopFrame(const Frame: String);
begin
  RunTo(FindFrame(Frame));
  Stop;
end;

procedure TSwfSpriteInstance.StopFrame(const Frame: Integer);
begin
  if Frame < 1 then
    RunTo(1)
  else
    RunTo(Frame);
  Stop;
end;

procedure TSwfSpriteInstance.SetVisible(const Value: Boolean);
begin
  Visible := Value;
end;

function TSwfSpriteInstance.Entry: TSwfDisplay;
begin
  Result := nil;
  if Parent = nil then
    Exit;
  Result := Parent.FindDisplay(Depth);
  if (Result <> nil) and (Result.Sprite <> Self) then
    Result := nil;
end;

procedure TSwfSpriteInstance.SetXPos(const X: Single);
var
  E: TSwfDisplay;
begin
  E := Entry;
  if E <> nil then
    E.Matrix.TX := X;
end;

procedure TSwfSpriteInstance.SetYPos(const Y: Single);
var
  E: TSwfDisplay;
begin
  E := Entry;
  if E <> nil then
    E.Matrix.TY := Y;
end;

procedure TSwfSpriteInstance.SetXScale(const Scale: Single);
var
  E: TSwfDisplay;
  CX, CY, L: Single;
begin
  E := Entry;
  if E = nil then
    Exit;
  CX := E.Matrix.XX;
  CY := E.Matrix.XY;
  L := Sqrt(Sqr(CX) + Sqr(CY));
  if L = 0 then
  begin
    E.Matrix.XX := Scale;
    E.Matrix.YX := 0;
  end else
  begin
    E.Matrix.XX := CX / L * Scale;
    E.Matrix.YX := CY / L * Scale;
  end;
end;

procedure TSwfSpriteInstance.SetAlpha(const A: Single);
var
  E: TSwfDisplay;
begin
  E := Entry;
  if E <> nil then
    E.Cxf.Mul.W := A;
end;

procedure TSwfSpriteInstance.SetMaterial(const Image: TCastleImage);
begin
  MaterialImage := Image;
  if Image <> nil then
  begin
    MaterialWidth := Image.Width;
    MaterialHeight := Image.Height;
  end else
  begin
    MaterialWidth := 0;
    MaterialHeight := 0;
  end;
end;

function TSwfSpriteInstance.ChildSprite(const AName: String): TSwfSpriteInstance;
var
  I: Integer;
begin
  for I := 0 to Display.Count - 1 do
    if (Display[I].Sprite <> nil) and SameText(Display[I].Name, AName) then
      Exit(Display[I].Sprite);
  Result := nil;
end;

procedure TSwfSpriteInstance.Describe(const Lines: TStrings; const Indent: String; const MaxDepth: Integer);
var
  I: Integer;
  D: TSwfDisplay;
begin
  for I := 0 to Display.Count - 1 do
  begin
    D := Display[I];
    if D.Sprite <> nil then
    begin
      Lines.Add(Format('%s%s: frame %d of %d%s%s', [Indent, Iff(D.Name = '', '(depth ' + IntToStr(D.Depth) + ')', D.Name),
        D.Sprite.CurrentFrame, D.Sprite.Def.FrameCount, Iff(D.Sprite.Visible, '', ', hidden'),
        Iff(D.Sprite.Playing, ', playing', '')]));
      if MaxDepth > 1 then
        D.Sprite.Describe(Lines, Indent + '  ', MaxDepth - 1);
    end else
    if (D.Text <> nil) and (D.Name <> '') then
      Lines.Add(Format('%s%s: text "%s"', [Indent, D.Name, D.Text.Text]));
  end;
end;

function TSwfSpriteInstance.ChildText(const AName: String): TSwfTextInstance;
var
  I: Integer;
begin
  for I := 0 to Display.Count - 1 do
    if (Display[I].Text <> nil) and SameText(Display[I].Name, AName) then
      Exit(Display[I].Text);
  Result := nil;
end;

function TSwfSpriteInstance.Nested(const Path: array of String): TSwfSpriteInstance;
var
  I: Integer;
begin
  Result := Self;
  for I := 0 to High(Path) do
  begin
    Result := Result.ChildSprite(Path[I]);
    if Result = nil then
      Exit;
  end;
end;

function TSwfSpriteInstance.NestedText(const Path: array of String): TSwfTextInstance;
var
  S: TSwfSpriteInstance;
  I: Integer;
begin
  Result := nil;
  if Length(Path) = 0 then
    Exit;
  S := Self;
  for I := 0 to High(Path) - 1 do
  begin
    S := S.ChildSprite(Path[I]);
    if S = nil then
      Exit;
  end;
  Result := S.ChildText(Path[High(Path)]);
end;

{ TD3Swf --------------------------------------------------------------------- }

constructor TD3Swf.Create;
begin
  inherited Create;
  FDict := specialize TObjectList<TSwfDictEntry>.Create(True);
  FNatives := specialize TDictionary<String, TSwfNative>.Create;
  FGlobals := TStringList.Create;
  FWarned := TStringList.Create;
  FWarned.Sorted := True;
end;

destructor TD3Swf.Destroy;
begin
  FreeAndNil(FRoot);
  FreeAndNil(FMain);
  FreeAndNil(FDict);
  FreeAndNil(FNatives);
  FreeAndNil(FGlobals);
  FreeAndNil(FWarned);
  FreeAndNil(FWhite);
  inherited;
end;

procedure TD3Swf.WarnOnce(const Key, Msg: String);
begin
  if FWarned.IndexOf(Key) >= 0 then
    Exit;
  FWarned.Add(Key);
  WritelnWarning('Doom3Swf', '%s: %s', [FPath, Msg]);
end;

function TD3Swf.DictCount: Integer;
begin
  Result := FDict.Count;
end;

function TD3Swf.Entry(const Id: Integer): TSwfDictEntry;
begin
  if (Id < 0) or (Id >= FDict.Count) then
    Exit(nil);
  Result := FDict[Id];
end;

function TD3Swf.Font(const Id: Integer): TD3FontSize;
var
  E: TSwfDictEntry;
  F: TD3Font;
begin
  Result := nil;
  E := Entry(Id);
  if (E = nil) or (E.Kind <> sdFont) then
    Exit;
  if not E.FontTried then
  begin
    E.FontTried := True;
    { the Doom 3 BFG font of that name (idFont::RemapFont) }
    F := D3Font(E.FontName);
    if F <> nil then
      E.Font := F.SizeFor(1);
  end;
  Result := E.Font;
end;

function TD3Swf.Atlas: TCastleImage;
var
  F: String;
begin
  if not FAtlasTried then
  begin
    FAtlasTried := True;
    F := FindImageFile(ChangeFileExt(FPath, ''), False);
    if F <> '' then
    try
      FAtlas := GuiSourceImage(F);
    except
      on E: Exception do
        WritelnWarning('Doom3Swf', 'Cannot load the image atlas "%s": %s', [F, E.Message]);
    end
    else
      WarnOnce('atlas', 'No image atlas');
  end;
  Result := FAtlas;
end;

var
  { the sprite ReadSprite reads: "main" or "c<dictionary index>" }
  DumpSpriteId: String;

{ env CD3_SWF_ACTIONS=<dir>: a sprite's ActionScript (DoAction and init
  actions) written to <dir>/<movie>_<id>_f<frame>_<k>.bin (id: main or
  c<dictionary index>) and its labels to <movie>_<id>.txt, to disassemble
  (tools/swf_actions.py) }
procedure DumpActions(const Sp: TSwfSprite; const MovieName: String);
var
  Dir, Base: String;
  I, F, K: Integer;
  Fs: TFileStream;
  Labels: TStringList;
begin
  Dir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('CD3_SWF_ACTIONS'));
  ForceDirectories(Dir);
  Base := Dir + ChangeFileExt(ExtractFileName(MovieName), '') + '_' + DumpSpriteId;
  Labels := TStringList.Create;
  try
    Labels.Add(Format('frames %d', [Sp.FrameCount]));
    for I := 0 to High(Sp.LabelNames) do
      Labels.Add(Format('label %d %s', [Sp.LabelFrames[I], Sp.LabelNames[I]]));
    Labels.SaveToFile(Base + '.txt');
  finally
    Labels.Free;
  end;
  K := 0;
  for I := 0 to High(Sp.Commands) do
    if (Sp.Commands[I].Tag = TagDoAction) and (Sp.Commands[I].Length > 0) then
    begin
      F := 0;
      while (F + 1 <= High(Sp.FrameOffsets)) and (Sp.FrameOffsets[F + 1] <= I) do
        Inc(F);
      Fs := TFileStream.Create(Format('%s_f%d_%d.bin', [Base, F + 1, K]), fmCreate);
      try
        Fs.WriteBuffer(Sp.Buffer[Sp.Commands[I].Start], Sp.Commands[I].Length);
      finally
        Fs.Free;
      end;
      Inc(K);
    end;
  for I := 0 to High(Sp.InitActions) do
    if Sp.InitActions[I].Length > 0 then
    begin
      Fs := TFileStream.Create(Format('%s_init_%d.bin', [Base, I]), fmCreate);
      try
        Fs.WriteBuffer(Sp.Buffer[Sp.InitActions[I].Start], Sp.InitActions[I].Length);
      finally
        Fs.Free;
      end;
    end;
end;

function TD3Swf.ReadSprite(const S: TStream): TSwfSprite;
var
  N, I, Size, P: Integer;
begin
  Result := TSwfSprite.Create;
  try
    Result.FrameCount := ReadU16BE(S);
    N := ReadI32BE(S);
    SetLength(Result.FrameOffsets, N);
    for I := 0 to N - 1 do
      Result.FrameOffsets[I] := ReadI32BE(S);
    N := ReadI32BE(S);
    SetLength(Result.LabelFrames, N);
    SetLength(Result.LabelNames, N);
    for I := 0 to N - 1 do
    begin
      Result.LabelFrames[I] := ReadI32BE(S);
      Result.LabelNames[I] := ReadStr(S);
    end;
    Size := ReadI32BE(S);
    if (Size < 0) or (Size > S.Size - S.Position) then
      raise Exception.Create('Bad sprite buffer');
    SetLength(Result.Buffer, Size);
    if Size > 0 then
      S.ReadBuffer(Result.Buffer[0], Size);
    P := 0;
    N := ReadI32BE(S);
    SetLength(Result.Commands, N);
    for I := 0 to N - 1 do
    begin
      Result.Commands[I].Tag := ReadI32BE(S);
      Result.Commands[I].Length := ReadI32BE(S);
      Result.Commands[I].Start := P;
      Inc(P, Result.Commands[I].Length);
    end;
    N := ReadI32BE(S);
    SetLength(Result.InitActions, N);
    for I := 0 to N - 1 do
    begin
      Result.InitActions[I].Tag := TagDoAction;
      Result.InitActions[I].Length := ReadI32BE(S);
      Result.InitActions[I].Start := P;
      Inc(P, Result.InitActions[I].Length);
    end;
    if P > Size then
      raise Exception.Create('Sprite commands past their buffer');
    for I := 0 to High(Result.FrameOffsets) do
      if (Result.FrameOffsets[I] < 0) or (Result.FrameOffsets[I] > Length(Result.Commands)) then
        raise Exception.Create('Bad frame offset');
    if GetEnvironmentVariable('CD3_SWF_ACTIONS') <> '' then
      DumpActions(Result, FPath);
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function TD3Swf.LoadFromStream(const S: TStream): Boolean;
var
  N, I, J, D, G, K: Integer;
  E: TSwfDictEntry;
  Sh: TSwfShape;

  procedure ReadVerts(var V: TSwfVec2Array);
  var
    C, Q: Integer;
  begin
    C := ReadI32BE(S);
    if (C < 0) or (C * 8 > S.Size - S.Position) then
      raise Exception.Create('Bad vertex count');
    SetLength(V, C);
    for Q := 0 to C - 1 do
      V[Q] := ReadVec2BE(S);
  end;

  procedure SkipVerts;
  var
    C: Integer;
  begin
    C := ReadI32BE(S);
    if (C < 0) or (C * 8 > S.Size - S.Position) then
      raise Exception.Create('Bad vertex count');
    S.Seek(C * 8, soCurrent);
  end;

  procedure ReadIndices(var V: TSwfWordArray);
  var
    C, Q: Integer;
  begin
    C := ReadI32BE(S);
    if (C < 0) or (C * 2 > S.Size - S.Position) then
      raise Exception.Create('Bad index count');
    SetLength(V, C);
    for Q := 0 to C - 1 do
      V[Q] := ReadU16BE(S);
  end;

var
  Verts: TSwfVec2Array;
  Indices: TSwfWordArray;
begin
  Result := False;
  FreeAndNil(FRoot);
  FreeAndNil(FMain);
  FDict.Clear;
  try
    if ReadU32BE(S) <> BswfMagic then
      Exit;
    S.Seek(8, soCurrent); { the time stamp }
    FFrameWidth := ReadFloatBE(S);
    FFrameHeight := ReadFloatBE(S);
    FFrameRate := ReadU16BE(S) / 256;
    if FFrameRate <= 0 then
      FFrameRate := 30;
    DumpSpriteId := 'main';
    FMain := ReadSprite(S);
    N := ReadI32BE(S);
    if (N < 0) or (N > 65536) then
      Exit;
    for I := 0 to N - 1 do
    begin
      E := TSwfDictEntry.Create;
      FDict.Add(E);
      K := ReadI32BE(S);
      if (K < 0) or (K > Ord(High(TSwfDictKind))) then
        raise Exception.CreateFmt('Bad dictionary entry kind %d', [K]);
      E.Kind := TSwfDictKind(K);
      case E.Kind of
        sdImage:
          begin
            E.ImageMaterial := ReadStr(S);
            for J := 0 to 1 do
            begin
              E.ImageSize[J] := ReadI32BE(S);
              E.ImageOffset[J] := ReadI32BE(S);
            end;
            E.ChannelScale.X := ReadFloatBE(S);
            E.ChannelScale.Y := ReadFloatBE(S);
            E.ChannelScale.Z := ReadFloatBE(S);
            E.ChannelScale.W := ReadFloatBE(S);
          end;
        sdShape, sdMorph:
          begin
            Sh := TSwfShape.Create;
            E.Shape := Sh;
            Sh.BoundsTL := ReadVec2BE(S);
            Sh.BoundsBR := ReadVec2BE(S);
            ReadVec2BE(S);
            ReadVec2BE(S);
            D := ReadI32BE(S);
            if (D < 0) or (D > 100000) then
              raise Exception.Create('Bad fill count');
            SetLength(Sh.Fills, D);
            for J := 0 to D - 1 do
            begin
              Sh.Fills[J].Kind := ReadU8(S);
              ReadU8(S); { the sub type }
              Sh.Fills[J].Color := ReadColor(S);
              ReadColor(S);
              Sh.Fills[J].Matrix := ReadMatrixBE(S);
              ReadMatrixBE(S);
              G := ReadU8(S);
              S.Seek(G * 10, soCurrent); { gradient records: unused here }
              ReadFloatBE(S);
              Sh.Fills[J].Bitmap := ReadU16BE(S);
              ReadVerts(Verts);
              Sh.Fills[J].Verts := Verts;
              SkipVerts;
              ReadIndices(Indices);
              Sh.Fills[J].Indices := Indices;
            end;
            D := ReadI32BE(S);
            if (D < 0) or (D > 100000) then
              raise Exception.Create('Bad line count');
            SetLength(Sh.Lines, D);
            for J := 0 to D - 1 do
            begin
              ReadU16BE(S);
              ReadU16BE(S);
              Sh.Lines[J].Color := ReadColor(S);
              ReadColor(S);
              ReadVerts(Verts);
              Sh.Lines[J].Verts := Verts;
              SkipVerts;
              ReadIndices(Indices);
              Sh.Lines[J].Indices := Indices;
            end;
          end;
        sdSprite:
          begin
            DumpSpriteId := 'c' + IntToStr(I);
            E.Sprite := ReadSprite(S);
          end;
        sdFont:
          begin
            E.FontName := ReadStr(S);
            ReadI16BE(S);
            ReadI16BE(S);
            ReadI16BE(S);
            D := ReadI32BE(S);
            if (D < 0) or (D > 65536) then
              raise Exception.Create('Bad glyph count');
            { the glyphs' outlines: the text draws with the BFG font's
              images instead (like idSWF) }
            for J := 0 to D - 1 do
            begin
              ReadU16BE(S);
              ReadI16BE(S);
              SkipVerts;
              G := ReadI32BE(S);
              if (G < 0) or (G * 2 > S.Size - S.Position) then
                raise Exception.Create('Bad index count');
              S.Seek(G * 2, soCurrent);
            end;
          end;
        sdText:
          begin
            { static texts: no BFG file draws one; read past }
            S.Seek(16 + 24, soCurrent);
            D := ReadI32BE(S);
            if (D < 0) or (D * 17 > S.Size - S.Position) then
              raise Exception.Create('Bad text record count');
            S.Seek(D * 17, soCurrent);
            D := ReadI32BE(S);
            if (D < 0) or (D * 8 > S.Size - S.Position) then
              raise Exception.Create('Bad glyph count');
            S.Seek(D * 8, soCurrent);
          end;
        sdEditText:
          begin
            E.Edit := TSwfEditText.Create;
            E.Edit.BoundsTL := ReadVec2BE(S);
            E.Edit.BoundsBR := ReadVec2BE(S);
            E.Edit.Flags := ReadU32BE(S);
            E.Edit.FontId := ReadU16BE(S);
            E.Edit.FontHeight := ReadU16BE(S);
            E.Edit.Color := ReadColor(S);
            E.Edit.MaxLength := ReadU16BE(S);
            E.Edit.Align := ReadI32BE(S);
            E.Edit.LeftMargin := ReadU16BE(S);
            E.Edit.RightMargin := ReadU16BE(S);
            E.Edit.Indent := ReadU16BE(S);
            E.Edit.Leading := ReadI16BE(S);
            E.Edit.Variable := ReadStr(S);
            E.Edit.InitialText := ReadStr(S);
          end;
      end;
    end;
  except
    on Ex: Exception do
    begin
      WritelnWarning('Doom3Swf', 'Cannot read "%s": %s', [FPath, Ex.Message]);
      FDict.Clear;
      FreeAndNil(FMain);
      Exit;
    end;
  end;
  FRoot := TSwfSpriteInstance.Create(Self, FMain, nil, 0);
  FRoot.RunTo(1);
  FRoot.RunActions;
  FTime := 0;
  Result := True;
end;

function TD3Swf.Load(const Path: String): Boolean;
var
  S: TStream;
begin
  Result := False;
  FPath := Path;
  S := D3Fs.OpenFile(Path);
  if S = nil then
    Exit;
  try
    Result := LoadFromStream(S);
  finally
    S.Free;
  end;
  if Result then
    WritelnLog('Doom3Swf', 'Flash "%s": %.0f x %.0f at %.0f fps, %d dictionary entries',
      [Path, FFrameWidth, FFrameHeight, FFrameRate, FDict.Count]);
end;

function TD3Swf.Nested(const Path: array of String): TSwfSpriteInstance;
begin
  if FRoot = nil then
    Exit(nil);
  Result := FRoot.Nested(Path);
end;

function TD3Swf.NestedText(const Path: array of String): TSwfTextInstance;
begin
  if FRoot = nil then
    Exit(nil);
  Result := FRoot.NestedText(Path);
end;

procedure TD3Swf.SetNative(const AName: String; const F: TSwfNative);
begin
  FNatives.AddOrSetValue(LowerCase(AName), F);
end;

procedure TD3Swf.Restart;
begin
  if FMain = nil then
    Exit;
  FreeAndNil(FRoot);
  FRoot := TSwfSpriteInstance.Create(Self, FMain, nil, 0);
  FRoot.RunTo(1);
  FRoot.RunActions;
  FTime := 0;
end;

procedure TD3Swf.PlaySound(const ShaderName: String);
begin
  if Assigned(FOnSound) and (ShaderName <> '') then
    FOnSound(ShaderName);
end;

procedure TD3Swf.Update(const Seconds: Single);
var
  Frames, I: Integer;
begin
  if FRoot = nil then
    Exit;
  FClock := FClock + Seconds;
  FTime := FTime + Seconds;
  Frames := Trunc(FTime * FFrameRate);
  FTime := FTime - Frames / FFrameRate;
  if Frames > 10 then
    Frames := 10;
  for I := 1 to Frames do
  begin
    FRoot.Run;
    FRoot.RunActions;
  end;
end;

{ ActionScript --------------------------------------------------------------- }

function ValNum(const N: Double): TSwfValue; forward;

function SwfValNum(const N: Double): TSwfValue;
begin
  Result := ValNum(N);
end;

function ValUndefined: TSwfValue;
begin
  Result.Kind := svUndefined;
  Result.Num := 0;
  Result.Str := '';
  Result.Obj := nil;
end;

function ValNum(const N: Double): TSwfValue;
begin
  Result := ValUndefined;
  Result.Kind := svNumber;
  Result.Num := N;
end;

function ValBool(const B: Boolean): TSwfValue;
begin
  Result := ValUndefined;
  Result.Kind := svBool;
  Result.Num := Ord(B);
end;

function ValStr(const S: String): TSwfValue;
begin
  Result := ValUndefined;
  Result.Kind := svString;
  Result.Str := S;
end;

function ValObj(const O: TObject): TSwfValue;
begin
  Result := ValUndefined;
  if O = nil then
    Exit;
  if O is TSwfSpriteInstance then
    Result.Kind := svSprite
  else
    Result.Kind := svText;
  Result.Obj := O;
end;

function ToNum(const V: TSwfValue): Double;
begin
  case V.Kind of
    svNumber, svBool: Result := V.Num;
    svString: Result := StrToFloatDef(V.Str, 0, DefaultFormatSettings);
    else Result := 0;
  end;
end;

function ToBool(const V: TSwfValue): Boolean;
begin
  case V.Kind of
    svNumber, svBool: Result := V.Num <> 0;
    svString: Result := V.Str <> '';
    svSprite, svText: Result := True;
    else Result := False;
  end;
end;

function ToStr(const V: TSwfValue): String;
begin
  case V.Kind of
    svString: Result := V.Str;
    svNumber:
      if Frac(V.Num) = 0 then
        Result := IntToStr(Round(V.Num))
      else
        Result := FloatToStr(V.Num, DefaultFormatSettings);
    svBool: Result := IfThen(V.Num <> 0, 'true', 'false');
    svSprite: Result := TSwfSpriteInstance(V.Obj).Name;
    else Result := '';
  end;
end;

procedure TD3Swf.RunScript(const This: TSwfSpriteInstance; const Data: PByte; const Len: Integer);
var
  Stack: array of TSwfValue;
  Top: Integer;
  Pool: array of String;
  P, PEnd, RecEnd: PByte;
  Op: Byte;
  RecLen, I, N, Steps: Integer;
  Target: TSwfSpriteInstance;
  A, B: TSwfValue;
  Args: TSwfValueArray;
  S: String;
  Native: TSwfNative;
  Lo, Hi: Cardinal;
  Q: QWord;
  D: Double;

  procedure Push(const V: TSwfValue);
  begin
    if Top >= Length(Stack) then
      SetLength(Stack, Top * 2 + 16);
    Stack[Top] := V;
    Inc(Top);
  end;

  function Pop: TSwfValue;
  begin
    if Top = 0 then
      Exit(ValUndefined);
    Dec(Top);
    Result := Stack[Top];
  end;

  function ReadCStr(var Ptr: PByte; const Limit: PByte): String;
  var
    Start: PByte;
  begin
    Start := Ptr;
    while (Ptr < Limit) and (Ptr^ <> 0) do
      Inc(Ptr);
    SetString(Result, PChar(Start), Ptr - Start);
    if Ptr < Limit then
      Inc(Ptr);
  end;

  function U16(const Ptr: PByte): Integer;
  begin
    Result := Ptr^ or (Integer(Ptr[1]) shl 8);
  end;

  function U32(const Ptr: PByte): Cardinal;
  begin
    Result := Cardinal(Ptr^) or (Cardinal(Ptr[1]) shl 8) or (Cardinal(Ptr[2]) shl 16) or (Cardinal(Ptr[3]) shl 24);
  end;

  { a variable: this, a child of the target, a game function's name }
  function GetVariable(const AName: String): TSwfValue;
  var
    Child: TSwfSpriteInstance;
    T: TSwfTextInstance;
  begin
    if SameText(AName, 'this') then
      Exit(ValObj(Target));
    if SameText(AName, '_root') then
      Exit(ValObj(FRoot));
    if SameText(AName, '_parent') then
      Exit(ValObj(Target.Parent));
    Child := Target.ChildSprite(AName);
    if Child <> nil then
      Exit(ValObj(Child));
    T := Target.ChildText(AName);
    if T <> nil then
      Exit(ValObj(T));
    I := FGlobals.IndexOfName(LowerCase(AName));
    if I >= 0 then
      Exit(ValStr(FGlobals.ValueFromIndex[I]));
    Result := ValUndefined;
  end;

  function GetMember(const Obj: TSwfValue; const AName: String): TSwfValue;
  var
    Sp: TSwfSpriteInstance;
    T: TSwfTextInstance;
    E: TSwfDisplay;
  begin
    Result := ValUndefined;
    if Obj.Kind = svSprite then
    begin
      Sp := TSwfSpriteInstance(Obj.Obj);
      if SameText(AName, '_visible') then
        Exit(ValBool(Sp.Visible));
      if SameText(AName, '_currentframe') then
        Exit(ValNum(Sp.CurrentFrame));
      if SameText(AName, '_totalframes') then
        Exit(ValNum(Sp.Def.FrameCount));
      if SameText(AName, '_name') then
        Exit(ValStr(Sp.Name));
      if SameText(AName, '_parent') then
        Exit(ValObj(Sp.Parent));
      E := Sp.Entry;
      if E <> nil then
      begin
        if SameText(AName, '_x') then
          Exit(ValNum(E.Matrix.TX));
        if SameText(AName, '_y') then
          Exit(ValNum(E.Matrix.TY));
        if SameText(AName, '_alpha') then
          Exit(ValNum(E.Cxf.Mul.W));
      end;
      if Sp.ChildSprite(AName) <> nil then
        Exit(ValObj(Sp.ChildSprite(AName)));
      if Sp.ChildText(AName) <> nil then
        Exit(ValObj(Sp.ChildText(AName)));
    end else
    if Obj.Kind = svText then
    begin
      T := TSwfTextInstance(Obj.Obj);
      if SameText(AName, 'text') then
        Exit(ValStr(T.Text));
      if SameText(AName, '_visible') then
        Exit(ValBool(T.Visible));
      if SameText(AName, 'textWidth') then
        Exit(ValNum(T.TextLength));
    end;
  end;

  procedure SetMember(const Obj: TSwfValue; const AName: String; const V: TSwfValue);
  var
    Sp: TSwfSpriteInstance;
    T: TSwfTextInstance;
  begin
    if Obj.Kind = svSprite then
    begin
      Sp := TSwfSpriteInstance(Obj.Obj);
      if SameText(AName, '_visible') then
        Sp.SetVisible(ToBool(V))
      else
      if SameText(AName, '_x') then
        Sp.SetXPos(ToNum(V))
      else
      if SameText(AName, '_y') then
        Sp.SetYPos(ToNum(V))
      else
      if SameText(AName, '_alpha') then
        Sp.SetAlpha(ToNum(V))
      else
      { idSWF's depth in stereo 3D: nothing on one view }
      if SameText(AName, '_stereoDepth') then
      else
        WarnOnce('set ' + AName, Format('ActionScript sets "%s" of a sprite (left out)', [AName]));
    end else
    if Obj.Kind = svText then
    begin
      T := TSwfTextInstance(Obj.Obj);
      if SameText(AName, 'text') then
        T.SetText(ToStr(V))
      else
      if SameText(AName, '_visible') then
        T.Visible := ToBool(V)
      else
      if SameText(AName, '_stroke') then
        T.Stroke := ToBool(V)
      else
      if SameText(AName, '_strokeStrength') then
        T.StrokeStrength := ToNum(V)
      else
      if SameText(AName, '_strokeWeight') then
        T.StrokeWeight := ToNum(V)
      else
        WarnOnce('settext ' + AName, Format('ActionScript sets "%s" of a text (left out)', [AName]));
    end;
  end;

  function PopArgs: TSwfValueArray;
  var
    K, C: Integer;
  begin
    C := Round(ToNum(Pop));
    if (C < 0) or (C > 64) then
      C := 0;
    SetLength(Result, C);
    for K := 0 to C - 1 do
      Result[K] := Pop;
  end;

  { a sprite's method (gotoAndPlay...); False when it isn't one }
  function CallSpriteMethod(const Sp: TSwfSpriteInstance; const AName: String;
    const Args: TSwfValueArray): Boolean;
  begin
    Result := True;
    if SameText(AName, 'gotoAndPlay') and (Length(Args) > 0) then
      Sp.PlayFrame(ToStr(Args[0]))
    else
    if SameText(AName, 'gotoAndStop') and (Length(Args) > 0) then
    begin
      if (Args[0].Kind = svNumber) and (Args[0].Num < 1) then
        Sp.StopFrame(1)
      else
        Sp.StopFrame(ToStr(Args[0]));
    end else
    if SameText(AName, 'play') then
      Sp.Play
    else
    if SameText(AName, 'stop') then
      Sp.Stop
    else
    if SameText(AName, 'nextFrame') then
    begin
      if Sp.CurrentFrame < Sp.Def.FrameCount then
        Sp.RunTo(Sp.CurrentFrame + 1);
    end else
    if SameText(AName, 'prevFrame') then
    begin
      if Sp.CurrentFrame > 1 then
        Sp.RunTo(Sp.CurrentFrame - 1);
    end else
      Result := False;
  end;

begin
  Top := 0;
  Target := This;
  P := Data;
  PEnd := Data + Len;
  Steps := 0;
  while P < PEnd do
  begin
    Inc(Steps);
    if Steps > 100000 then
    begin
      WarnOnce('loop', 'ActionScript ran too long (stopped)');
      Exit;
    end;
    Op := P^;
    Inc(P);
    RecLen := 0;
    if Op >= $80 then
    begin
      if P + 2 > PEnd then
        Exit;
      RecLen := U16(P);
      Inc(P, 2);
      if P + RecLen > PEnd then
        Exit;
    end;
    RecEnd := P + RecLen;
    case Op of
      $00: Exit;
      $04: if Target.CurrentFrame < Target.Def.FrameCount then
             Target.RunTo(Target.CurrentFrame + 1);
      $05: if Target.CurrentFrame > 1 then
             Target.RunTo(Target.CurrentFrame - 1);
      $06: Target.Play;
      $07: Target.Stop;
      $81: if RecLen >= 2 then
             Target.RunTo(U16(P) + 1);
      $8B: { SetTarget }
        begin
          S := ReadCStr(P, RecEnd);
          if S = '' then
            Target := This
          else
          begin
            Target := This.ChildSprite(S);
            if Target = nil then
              Target := This;
          end;
        end;
      $9F: { GotoFrame2: a frame number or label from the stack }
        begin
          A := Pop;
          N := 0;
          if (RecLen >= 3) and ((P^ and 2) <> 0) then
            N := U16(P + 1);
          if A.Kind = svString then
            N := N + Target.FindFrame(A.Str)
          else
            N := N + Round(ToNum(A));
          if (RecLen >= 1) and ((P^ and 1) <> 0) then
            Target.Play
          else
            Target.Stop;
          if N >= 1 then
            Target.RunTo(N);
        end;
      $8C: { GoToLabel }
        begin
          S := ReadCStr(P, RecEnd);
          Target.RunTo(Target.FindFrame(S));
        end;
      $88: { ConstantPool }
        begin
          N := U16(P);
          Inc(P, 2);
          SetLength(Pool, N);
          for I := 0 to N - 1 do
            Pool[I] := ReadCStr(P, RecEnd);
        end;
      $96: { Push }
        while P < RecEnd do
        begin
          Op := P^;
          Inc(P);
          case Op of
            0: Push(ValStr(ReadCStr(P, RecEnd)));
            1:
              begin
                Lo := U32(P);
                Inc(P, 4);
                Push(ValNum(PSingle(@Lo)^));
              end;
            2: begin A := ValUndefined; A.Kind := svNull; Push(A); end;
            3: Push(ValUndefined);
            4: begin Inc(P); Push(ValUndefined); end; { registers: not used by BFG's frames }
            5: begin Push(ValBool(P^ <> 0)); Inc(P); end;
            6:
              begin
                { a double: its high word first }
                Hi := U32(P);
                Lo := U32(P + 4);
                Inc(P, 8);
                Q := (QWord(Hi) shl 32) or Lo;
                Move(Q, D, 8);
                Push(ValNum(D));
              end;
            7: begin Push(ValNum(Integer(U32(P)))); Inc(P, 4); end;
            8:
              begin
                I := P^;
                Inc(P);
                if I < Length(Pool) then
                  Push(ValStr(Pool[I]))
                else
                  Push(ValUndefined);
              end;
            9:
              begin
                I := U16(P);
                Inc(P, 2);
                if I < Length(Pool) then
                  Push(ValStr(Pool[I]))
                else
                  Push(ValUndefined);
              end;
            else
              begin
                WarnOnce('push', Format('ActionScript push of type %d', [Op]));
                Exit;
              end;
          end;
        end;
      $17: Pop;
      $4C: { PushDuplicate }
        begin
          A := Pop;
          Push(A);
          Push(A);
        end;
      $1C: Push(GetVariable(ToStr(Pop)));
      $1D: { SetVariable }
        begin
          A := Pop;
          S := LowerCase(ToStr(Pop));
          FGlobals.Values[S] := ToStr(A);
        end;
      $4E: { GetMember }
        begin
          A := Pop;
          B := Pop;
          Push(GetMember(B, ToStr(A)));
        end;
      $4F: { SetMember }
        begin
          A := Pop;
          S := ToStr(Pop);
          B := Pop;
          SetMember(B, S, A);
        end;
      $3D: { CallFunction }
        begin
          S := ToStr(Pop);
          Args := PopArgs;
          NativeResult := ValUndefined;
          if FNatives.TryGetValue(LowerCase(S), Native) then
            Native(Self, Args)
          else
          if not CallSpriteMethod(Target, S, Args) then
            WarnOnce('call ' + S, Format('ActionScript calls "%s" (not there)', [S]));
          Push(NativeResult);
        end;
      $52: { CallMethod }
        begin
          S := ToStr(Pop);
          A := Pop;
          Args := PopArgs;
          NativeResult := ValUndefined;
          if (A.Kind = svSprite) and CallSpriteMethod(TSwfSpriteInstance(A.Obj), S, Args) then
          else
          if FNatives.TryGetValue(LowerCase(S), Native) then
            Native(Self, Args)
          else
            WarnOnce('method ' + S, Format('ActionScript calls the method "%s" (not there)', [S]));
          Push(NativeResult);
        end;
      $12: Push(ValBool(not ToBool(Pop)));
      $0A, $47: { Add, Add2 }
        begin
          A := Pop;
          B := Pop;
          if (Op = $47) and ((A.Kind = svString) or (B.Kind = svString)) then
            Push(ValStr(ToStr(B) + ToStr(A)))
          else
            Push(ValNum(ToNum(B) + ToNum(A)));
        end;
      $0B: begin A := Pop; B := Pop; Push(ValNum(ToNum(B) - ToNum(A))); end;
      $0C: begin A := Pop; B := Pop; Push(ValNum(ToNum(B) * ToNum(A))); end;
      $0D:
        begin
          A := Pop;
          B := Pop;
          if ToNum(A) = 0 then
            Push(ValNum(0))
          else
            Push(ValNum(ToNum(B) / ToNum(A)));
        end;
      $0E, $49, $66: { Equals, Equals2, StrictEquals }
        begin
          A := Pop;
          B := Pop;
          if (A.Kind in [svString]) and (B.Kind in [svString]) then
            Push(ValBool(A.Str = B.Str))
          else
          if (A.Kind in [svSprite, svText]) or (B.Kind in [svSprite, svText]) then
            Push(ValBool(A.Obj = B.Obj))
          else
            Push(ValBool(ToNum(A) = ToNum(B)));
        end;
      $0F, $48: begin A := Pop; B := Pop; Push(ValBool(ToNum(B) < ToNum(A))); end;
      $67: begin A := Pop; B := Pop; Push(ValBool(ToNum(B) > ToNum(A))); end;
      $10: begin A := Pop; B := Pop; Push(ValBool(ToBool(B) and ToBool(A))); end;
      $11: begin A := Pop; B := Pop; Push(ValBool(ToBool(B) or ToBool(A))); end;
      $50: Push(ValNum(ToNum(Pop) + 1));
      $51: Push(ValNum(ToNum(Pop) - 1));
      $99: { Jump }
        begin
          P := RecEnd + SmallInt(U16(P));
          if (P < Data) or (P > PEnd) then
            Exit;
          Continue;
        end;
      $9D: { If }
        begin
          I := SmallInt(U16(P));
          if ToBool(Pop) then
          begin
            P := RecEnd + I;
            if (P < Data) or (P > PEnd) then
              Exit;
            Continue;
          end;
        end;
      else
        begin
          WarnOnce(Format('op %x', [Op]), Format('ActionScript action $%x isn''t run (the rest of that script is left out)', [Op]));
          Exit;
        end;
    end;
    P := RecEnd;
  end;
end;

{ Drawing -------------------------------------------------------------------- }

procedure TD3Swf.RecordDraws(const Width, Height: Integer; const List: TSwfDrawList;
  const Append: Boolean);
var
  Scale: Single;
  M: TSwfMatrix;
begin
  if not Append then
    List.Clear;
  List.Width := Width;
  List.Height := Height;
  if (FRoot = nil) or (FFrameHeight <= 0) or (Width <= 0) or (Height <= 0) then
    Exit;
  FList := List;
  FSysWidth := Width;
  FSysHeight := Height;
  { idSWF::Render: the movie's height fills the screen, centered across }
  Scale := Height / FFrameHeight;
  M := SwfIdentity;
  M.XX := Scale;
  M.YY := Scale;
  M.TX := 0.5 * (Width - FFrameWidth * Scale);
  M.TY := 0.5 * (Height - FFrameHeight * Scale);
  RecordSprite(FRoot, M, SwfCxfIdentity, 0, 0, nil, 0, 0);
  FList := nil;
end;

function TD3Swf.ScreenToMovie(const X, Y: Single; const Width, Height: Integer): TVector2;
var
  Scale: Single;
begin
  if FFrameHeight <= 0 then
    Exit(Vector2(X, Y));
  Scale := Height / FFrameHeight;
  Result := Vector2((X - 0.5 * (Width - FFrameWidth * Scale)) / Scale,
    (Y - 0.5 * (Height - FFrameHeight * Scale)) / Scale);
end;

function TD3Swf.HitTest(const X, Y: Single; const Width, Height: Integer): TSwfSpriteInstance;
var
  Scale: Single;
  M: TSwfMatrix;
begin
  Result := nil;
  if (FRoot = nil) or (FFrameHeight <= 0) or (Width <= 0) or (Height <= 0) then
    Exit;
  FSysWidth := Width;
  FSysHeight := Height;
  Scale := Height / FFrameHeight;
  M := SwfIdentity;
  M.XX := Scale;
  M.YY := Scale;
  M.TX := 0.5 * (Width - FFrameWidth * Scale);
  M.TY := 0.5 * (Height - FFrameHeight * Scale);
  Result := HitSprite(FRoot, M, X, Y, nil);
end;

function TD3Swf.HitSprite(const Inst: TSwfSpriteInstance; const M: TSwfMatrix;
  const X, Y: Single; ParentTarget: TSwfSpriteInstance): TSwfSpriteInstance;

  function InTriangle(const A, B, C: TVector2): Boolean;
  var
    D1, D2, D3: Single;
  begin
    D1 := (X - B.X) * (A.Y - B.Y) - (A.X - B.X) * (Y - B.Y);
    D2 := (X - C.X) * (B.Y - C.Y) - (B.X - C.X) * (Y - C.Y);
    D3 := (X - A.X) * (C.Y - A.Y) - (C.X - A.X) * (Y - A.Y);
    Result := ((D1 > 0) and (D2 > 0) and (D3 > 0)) or ((D1 < 0) and (D2 < 0) and (D3 < 0));
  end;

  function InShape(const Shape: TSwfShape; const SM: TSwfMatrix): Boolean;
  var
    F, J: Integer;
  begin
    Result := False;
    for F := 0 to High(Shape.Fills) do
    begin
      J := 0;
      while J + 2 <= High(Shape.Fills[F].Indices) do
      begin
        if InTriangle(SwfTransform(SM, Shape.Fills[F].Verts[Shape.Fills[F].Indices[J]].X, Shape.Fills[F].Verts[Shape.Fills[F].Indices[J]].Y),
          SwfTransform(SM, Shape.Fills[F].Verts[Shape.Fills[F].Indices[J + 1]].X, Shape.Fills[F].Verts[Shape.Fills[F].Indices[J + 1]].Y),
          SwfTransform(SM, Shape.Fills[F].Verts[Shape.Fills[F].Indices[J + 2]].X, Shape.Fills[F].Verts[Shape.Fills[F].Indices[J + 2]].Y)) then
          Exit(True);
        Inc(J, 3);
      end;
    end;
  end;

  function InText(const T: TSwfTextInstance; const TM: TSwfMatrix): Boolean;
  var
    E: TSwfEditText;
    L, R, W: Single;
    TL, TR, BR, BL: TVector2;
  begin
    E := T.Edit;
    W := T.TextLength;
    L := E.BoundsTL.X;
    R := E.BoundsBR.X;
    case E.Align of
      0: R := L + W;
      1: L := R - W;
      2:
        begin
          L := 0.5 * (E.BoundsTL.X + E.BoundsBR.X) - 0.5 * W;
          R := L + W;
        end;
    end;
    TL := SwfTransform(TM, L, E.BoundsTL.Y);
    TR := SwfTransform(TM, R, E.BoundsTL.Y);
    BR := SwfTransform(TM, R, E.BoundsBR.Y);
    BL := SwfTransform(TM, L, E.BoundsBR.Y);
    Result := InTriangle(TL, TR, BR) or InTriangle(TL, BR, BL);
  end;

var
  I: Integer;
  D: TSwfDisplay;
  E: TSwfDictEntry;
  M2: TSwfMatrix;
  Hit: TSwfSpriteInstance;
begin
  Result := nil;
  if not Inst.Visible then
    Exit;
  { idSWF::HitTest: a sprite drawn invisible by its entry's alpha is out }
  if (Inst.Entry <> nil) and (Inst.Entry.Cxf.Mul.W + Inst.Entry.Cxf.Add.W < 0.001) then
    Exit;
  if Inst.MouseTarget then
    ParentTarget := Inst;
  for I := 0 to Inst.Display.Count - 1 do
  begin
    D := Inst.Display[I];
    E := Entry(D.CharacterId);
    if E = nil then
      Continue;
    M2 := SwfMultiply(D.Matrix, M);
    if E.Kind = sdSprite then
    begin
      if D.Sprite = nil then
        Continue;
      Hit := HitSprite(D.Sprite, EdgeMatrix(D, M, M2), X, Y, ParentTarget);
      if (Hit <> nil) and Hit.Visible then
        Result := Hit;
    end else
    if ParentTarget = nil then
      Continue
    else
    if E.Kind = sdShape then
    begin
      if InShape(E.Shape, M2) then
        Result := ParentTarget;
    end else
    if (E.Kind = sdEditText) and (D.Text <> nil) and (D.Text.Text <> '') then
    begin
      if InText(D.Text, M2) then
        Result := ParentTarget;
    end;
  end;
end;

function TD3Swf.EdgeMatrix(const D: TSwfDisplay; const M, Placed: TSwfMatrix): TSwfMatrix;
var
  N: String;
  WAdj, HAdj: Single;
  M2: TSwfMatrix;
begin
  M2 := Placed;
  N := D.Sprite.Name;
  if Copy(N, 1, 1) = '_' then
  begin
    { the screen edge names: placed at the screen's edges and corners
      (idSWF::RenderSprite), titleSafe in from them }
    WAdj := TitleSafe * FFrameWidth;
    HAdj := TitleSafe * FFrameHeight;
    if SameText(N, '_fullScreen') then
    begin
      M2.TX := D.Matrix.TX * M.XX;
      M2.TY := D.Matrix.TY * M.YY;
      M2.XX := FSysWidth / FFrameWidth;
      M2.YY := FSysHeight / FFrameHeight;
    end;
    if SameText(N, '_absTop') then
      M2.TY := D.Matrix.TY * M.YY
    else
    if SameText(N, '_top') then
      M2.TY := (D.Matrix.TY + HAdj) * M.YY
    else
    if SameText(N, '_topLeft') then
    begin
      M2.TX := (D.Matrix.TX + WAdj) * M.XX;
      M2.TY := (D.Matrix.TY + HAdj) * M.YY;
    end else
    if SameText(N, '_left') then
      M2.TX := (D.Matrix.TX + WAdj) * M.XX
    else
    if Pos('_absleft', LowerCase(N)) > 0 then
      M2.TX := D.Matrix.TX * M.XX
    else
    if SameText(N, '_bottomLeft') then
    begin
      M2.TX := (D.Matrix.TX + WAdj) * M.XX;
      M2.TY := FSysHeight - (FFrameHeight - D.Matrix.TY + HAdj) * M.YY;
    end else
    if SameText(N, '_absBottom') then
      M2.TY := FSysHeight - (FFrameHeight - D.Matrix.TY) * M.YY
    else
    if SameText(N, '_bottom') then
      M2.TY := FSysHeight - (FFrameHeight - D.Matrix.TY + HAdj) * M.YY
    else
    if SameText(N, '_topRight') then
    begin
      M2.TX := FSysWidth - (FFrameWidth - D.Matrix.TX + WAdj) * M.XX;
      M2.TY := (D.Matrix.TY + HAdj) * M.YY;
    end else
    if SameText(N, '_right') then
      M2.TX := FSysWidth - (FFrameWidth - D.Matrix.TX + WAdj) * M.XX
    else
    if Pos('_absRight', N) > 0 then
      M2.TX := FSysWidth - (FFrameWidth - D.Matrix.TX) * M.XX
    else
    if SameText(N, '_bottomRight') then
    begin
      M2.TX := FSysWidth - (FFrameWidth - D.Matrix.TX + WAdj) * M.XX;
      M2.TY := FSysHeight - (FFrameHeight - D.Matrix.TY + HAdj) * M.YY;
    end else
    if SameText(N, '_absTopLeft') then
    begin
      M2.TX := D.Matrix.TX * M.XX;
      M2.TY := D.Matrix.TY * M.YY;
    end else
    if SameText(N, '_absTopRight') then
    begin
      M2.TX := FSysWidth - (FFrameWidth - D.Matrix.TX) * M.XX;
      M2.TY := D.Matrix.TY * M.YY;
    end else
    if SameText(N, '_absBottomLeft') then
    begin
      M2.TX := D.Matrix.TX * M.XX;
      M2.TY := FSysHeight - (FFrameHeight - D.Matrix.TY) * M.YY;
    end else
    if SameText(N, '_absBottomRight') then
    begin
      M2.TX := FSysWidth - (FFrameWidth - D.Matrix.TX) * M.XX;
      M2.TY := FSysHeight - (FFrameHeight - D.Matrix.TY) * M.YY;
    end;
  end;
  Result := M2;
end;

procedure TD3Swf.RecordSprite(const Inst: TSwfSpriteInstance; const M: TSwfMatrix;
  const Cxf: TSwfCxf; const Blend, Masks: Integer;
  const MatImage: TCastleImage; const MatW, MatH: Integer);
var
  Active: array of TSwfDisplay;
  ActiveCount, I, J: Integer;
  D: TSwfDisplay;
  E: TSwfDictEntry;
  M2: TSwfMatrix;
  C2: TSwfCxf;
  B2: Integer;
  Img: TCastleImage;
  IW, IH: Integer;

  procedure RecordMask(const Mask: TSwfDisplay; const Mode: Integer);
  var
    ME: TSwfDictEntry;
  begin
    ME := Entry(Mask.CharacterId);
    if (ME <> nil) and (ME.Kind in [sdShape, sdMorph]) then
      RecordShape(ME.Shape, SwfMultiply(Mask.Matrix, M), SwfCxfMultiply(Mask.Cxf, Cxf), 0, Mode, nil, 0, 0);
  end;

begin
  if not Inst.Visible then
    Exit;
  if Cxf.Mul.W + Cxf.Add.W <= AlphaEpsilon then
    Exit;
  SetLength(Active, 0);
  ActiveCount := 0;
  for I := 0 to Inst.Display.Count - 1 do
  begin
    D := Inst.Display[I];
    J := 0;
    while J < ActiveCount do
    begin
      if D.Depth > Active[J].ClipDepth then
      begin
        RecordMask(Active[J], -2);
        Active[J] := Active[ActiveCount - 1];
        Dec(ActiveCount);
      end else
        Inc(J);
    end;
    if D.ClipDepth > 0 then
    begin
      if ActiveCount >= Length(Active) then
        SetLength(Active, ActiveCount + 8);
      Active[ActiveCount] := D;
      Inc(ActiveCount);
      RecordMask(D, -1);
      Continue;
    end;
    E := Entry(D.CharacterId);
    if E = nil then
      Continue;
    M2 := SwfMultiply(D.Matrix, M);
    C2 := SwfCxfMultiply(D.Cxf, Cxf);
    if D.BlendMode <> 0 then
      B2 := D.BlendMode
    else
      B2 := Blend;
    Img := MatImage;
    IW := MatW;
    IH := MatH;
    if Inst.MaterialImage <> nil then
    begin
      Img := Inst.MaterialImage;
      IW := Inst.MaterialWidth;
      IH := Inst.MaterialHeight;
    end;
    if E.Kind = sdSprite then
    begin
      if D.Sprite = nil then
        Continue;
      M2 := EdgeMatrix(D, M, M2);
      RecordSprite(D.Sprite, M2, C2, B2, Masks + ActiveCount, Img, IW, IH);
    end else
    if E.Kind in [sdShape, sdMorph] then
      RecordShape(E.Shape, M2, C2, B2, Masks + ActiveCount, Img, IW, IH)
    else
    if (E.Kind = sdEditText) and (D.Text <> nil) then
      RecordEditText(D.Text, M2, C2, B2, Masks + ActiveCount);
  end;
  for J := 0 to ActiveCount - 1 do
    RecordMask(Active[J], -2);
end;

procedure TD3Swf.RecordShape(const Shape: TSwfShape; const M: TSwfMatrix;
  const Cxf: TSwfCxf; const Blend, Stencil: Integer;
  const MatImage: TCastleImage; const MatW, MatH: Integer);
var
  I, J, K: Integer;
  Fill: ^TSwfFill;
  Img, AtlasImg: TCastleImage;
  Kind: TSwfTexKind;
  Col: TSwfCxf;
  Inv: TSwfMatrix;
  Size, AtlasScale, AtlasBias, XY, ST: TVector2;
  UseAtlas, HasTex: Boolean;
  E: TSwfDictEntry;
  Mul, Add: TVector4;
begin
  for I := 0 to High(Shape.Fills) do
  begin
    Fill := @Shape.Fills[I];
    Col := SwfCxfIdentity;
    Img := nil;
    Kind := stWhite;
    Inv := SwfIdentity;
    Size := Vector2(1, 1);
    AtlasScale := Vector2(0, 0);
    AtlasBias := Vector2(0, 0);
    UseAtlas := False;
    HasTex := Fill^.Kind <> 0;
    if Stencil < 0 then
    begin
      { a mask: only its shape counts }
      HasTex := False;
    end else
    if MatImage <> nil then
    begin
      Img := MatImage;
      Kind := stImage;
      Inv.XX := 1 / 20;
      Inv.YY := 1 / 20;
    end else
    if Fill^.Kind = 0 then
      Col.Mul := Fill^.Color
    else
    if (Fill^.Kind = 4) and (Fill^.Bitmap <> 65535) then
    begin
      E := Entry(Fill^.Bitmap);
      AtlasImg := Atlas;
      if (E = nil) or (E.Kind <> sdImage) or (AtlasImg = nil) then
        Continue;
      Img := AtlasImg;
      Kind := stImage;
      for K := 0 to 1 do
      begin
        Size.Data[K] := E.ImageSize[K];
        if K = 0 then
        begin
          AtlasScale.Data[K] := E.ImageSize[K] / AtlasImg.Width;
          AtlasBias.Data[K] := E.ImageOffset[K] / AtlasImg.Width;
        end else
        begin
          AtlasScale.Data[K] := E.ImageSize[K] / AtlasImg.Height;
          AtlasBias.Data[K] := E.ImageOffset[K] / AtlasImg.Height;
        end;
      end;
      Col.Mul := E.ChannelScale;
      UseAtlas := True;
      Inv := SwfInverse(Fill^.Matrix);
    end;
    Col := SwfCxfMultiply(Col, Cxf);
    if (Stencil >= 0) and (Col.Mul.W + Col.Add.W <= AlphaEpsilon) then
      Continue;
    if MatW > 0 then
      Size.X := MatW;
    if MatH > 0 then
      Size.Y := MatH;
    FList.Begin_(Img, Kind, Blend, Stencil);
    Mul := Col.Mul;
    Add := Col.Add;
    for J := 0 to High(Fill^.Indices) do
    begin
      K := Fill^.Indices[J];
      if K > High(Fill^.Verts) then
        Continue;
      XY := Fill^.Verts[K];
      ST := Vector2(0, 0);
      if HasTex then
      begin
        { the vertexes are pixels, the fill's matrix twips (1/20) }
        ST.X := (XY.X - Shape.BoundsTL.X) / Size.X * 20;
        ST.Y := (XY.Y - Shape.BoundsTL.Y) / Size.Y * 20;
        ST := SwfTransform(Inv, ST.X, ST.Y);
        if UseAtlas then
          ST := Vector2(ST.X * AtlasScale.X + AtlasBias.X, ST.Y * AtlasScale.Y + AtlasBias.Y);
        ST.X := Clamped(ST.X, 0.001, 0.999);
        ST.Y := Clamped(ST.Y, 0.001, 0.999);
      end;
      { images start at their bottom row here (Doom 3's t goes down) }
      FList.AddVertex(SwfTransform(M, XY.X, XY.Y), Vector2(ST.X, 1 - ST.Y), Mul, Add);
    end;
  end;
  { lines: one pixel wide strokes drawn as their triangles (no BFG HUD
    has any) }
  if Stencil < 0 then
    Exit;
  for I := 0 to High(Shape.Lines) do
  begin
    Col := SwfCxfIdentity;
    Col.Mul := Shape.Lines[I].Color;
    Col := SwfCxfMultiply(Col, Cxf);
    if Col.Mul.W + Col.Add.W <= AlphaEpsilon then
      Continue;
    FList.Begin_(nil, stWhite, Blend, Stencil);
    for J := 0 to High(Shape.Lines[I].Indices) do
    begin
      K := Shape.Lines[I].Indices[J];
      if K > High(Shape.Lines[I].Verts) then
        Continue;
      XY := Shape.Lines[I].Verts[K];
      FList.AddVertex(SwfTransform(M, XY.X, XY.Y), Vector2(0, 0), Col.Mul, Col.Add);
    end;
  end;
end;

procedure TD3Swf.RecordQuad(const M: TSwfMatrix; const X0, Y0, X1, Y1, S0, T0, S1, T1: Single;
  const Color: TVector4);
var
  P00, P10, P11, P01: TVector2;
  Z: TVector4;
begin
  P00 := SwfTransform(M, X0, Y0);
  P10 := SwfTransform(M, X1, Y0);
  P11 := SwfTransform(M, X1, Y1);
  P01 := SwfTransform(M, X0, Y1);
  Z := Vector4(0, 0, 0, 0);
  FList.AddVertex(P00, Vector2(S0, 1 - T0), Color, Z);
  FList.AddVertex(P10, Vector2(S1, 1 - T0), Color, Z);
  FList.AddVertex(P11, Vector2(S1, 1 - T1), Color, Z);
  FList.AddVertex(P00, Vector2(S0, 1 - T0), Color, Z);
  FList.AddVertex(P11, Vector2(S1, 1 - T1), Color, Z);
  FList.AddVertex(P01, Vector2(S0, 1 - T1), Color, Z);
end;

{ the lines of a text field: breaks at newlines (multiline fields) and,
  past the right edge, at the last space or hyphen }
procedure SwfBreakLines(const Font: TD3FontSize; const Txt: String; const Flags: Cardinal;
  const GlyphScale: Single; const Stroke: Boolean; const StrokeWeight: Single;
  const BoundsL, BoundsR: Single; const MaxLines: Integer; const Lines: TStrings);
var
  Cur: String;
  X, Skip, LastBreakX: Single;
  LastBreak, I: Integer;
begin
  Cur := '';
  X := BoundsL;
  LastBreak := 0;
  LastBreakX := 0;
  I := 1;
  while I <= Length(Txt) do
  begin
    if Txt[I] = #10 then
    begin
      if (Flags and EtMultiline) = 0 then
        Break;
      Lines.Add(Cur);
      Cur := '';
      X := BoundsL;
      LastBreak := 0;
      Inc(I);
      Continue;
    end;
    Skip := Font.Glyphs[Ord(Txt[I])].XSkip * GlyphScale;
    if Stroke then
      Skip := Skip + StrokeGlyphSpacer * StrokeWeight * GlyphScale;
    if X + Skip > BoundsR then
    begin
      if (Flags and (EtMultiline or EtWordWrap)) <> 0 then
      begin
        if LastBreak > 0 then
        begin
          if MaxLines = 1 then
          begin
            Cur := Copy(Cur, 1, Max(0, Length(Cur) - 3)) + '...';
            Break;
          end;
          Lines.Add(Copy(Cur, 1, LastBreak));
          Cur := Copy(Cur, LastBreak + 1, MaxInt);
          X := X - LastBreakX;
        end else
        begin
          Lines.Add(Cur);
          Cur := '';
          X := BoundsL;
        end;
        LastBreak := 0;
      end else
        Break;
    end;
    Cur := Cur + Txt[I];
    X := X + Skip;
    if (Txt[I] = ' ') or (Txt[I] = '-') then
    begin
      LastBreak := Length(Cur);
      LastBreakX := X;
    end;
    Inc(I);
  end;
  Lines.Add(Cur);
end;

{ idSWF::RenderEditText: the text laid out in its field (word wrap, lines,
  alignment), each glyph a quad of the BFG font's page, with the stroke
  (four black copies around it) when the game set one. }
procedure TD3Swf.RecordEditText(const T: TSwfTextInstance; const M: TSwfMatrix;
  const Cxf: TSwfCxf; const Blend, Stencil: Integer);
const
  StrokeX: array [0..3] of Integer = (-1, 1, -1, 1);
  StrokeY: array [0..3] of Integer = (-1, -1, 1, 1);
var
  Ed: TSwfEditText;
  Fnt: TD3FontSize;
  Txt: String;
  XScale, YScale, GlyphScale, LineSpacing, X, Y, Width, BaseLine, Skip: Single;
  BoundsL, BoundsR, BoundsT, BoundsB: Single;
  Mx: TSwfMatrix;
  Color, StrokeColor: TVector4;
  Lines: TStringList;
  Cur: String;
  MaxLines, I, Li, K, C: Integer;
  G: ^TD3FontGlyph;
  GX, GY, GW, GH, PW, PH: Single;

  function GlyphSkip(const Ch: Char): Single;
  begin
    Result := Fnt.Glyphs[Ord(Ch)].XSkip * GlyphScale;
    if T.Stroke then
      Result := Result + StrokeGlyphSpacer * T.StrokeWeight * GlyphScale;
  end;

begin
  if not T.Visible then
    Exit;
  Ed := T.Edit;
  if T.Paragraph then
    Txt := T.ParagraphText(Round(FClock * 1000))
  else
    Txt := D3LangString(T.Text);
  if Txt = '' then
    Exit;
  Fnt := Self.Font(Ed.FontId);
  if (Fnt = nil) or (Fnt.Glyphs[Ord('A')].Page = nil) then
    Exit;
  XScale := Sqrt(Sqr(M.XX) + Sqr(M.YX));
  YScale := Sqrt(Sqr(M.XY) + Sqr(M.YY));
  if (XScale <= 0) or (YScale <= 0) then
    Exit;
  Mx := M;
  Mx.XX := Mx.XX / XScale;
  Mx.XY := Mx.XY / XScale;
  Mx.YY := Mx.YY / YScale;
  Mx.YX := Mx.YX / YScale;
  GlyphScale := Ed.FontHeight / 20 * YScale / 48;
  Color := T.Color * Cxf.Mul + Cxf.Add;
  if Color.W <= AlphaEpsilon then
    Exit;
  BoundsL := XScale * (Ed.BoundsTL.X + Ed.LeftMargin / 20);
  BoundsR := XScale * (Ed.BoundsBR.X - Ed.RightMargin / 20);
  LineSpacing := Fnt.Ascender * 1.15 * GlyphScale;
  if Ed.Leading <> 0 then
    LineSpacing := LineSpacing + Ed.Leading / 20;
  BoundsT := YScale * (Ed.BoundsTL.Y + 1.15 * GlyphScale);
  BoundsB := YScale * Ed.BoundsBR.Y;
  if (Ed.Flags and EtAutosize) <> 0 then
  begin
    BoundsR := FFrameWidth;
    BoundsB := FFrameHeight;
  end;
  if LineSpacing <= 0 then
    Exit;
  MaxLines := Trunc((BoundsB - BoundsT) / LineSpacing);
  if MaxLines = 0 then
    MaxLines := 1;

  Lines := TStringList.Create;
  try
    SwfBreakLines(Fnt, Txt, Ed.Flags, GlyphScale, T.Stroke, T.StrokeWeight,
      BoundsL, BoundsR, MaxLines, Lines);

    PW := Fnt.Glyphs[Ord('A')].Page.Width;
    PH := Fnt.Glyphs[Ord('A')].Page.Height;
    StrokeColor := Vector4(0, 0, 0, T.StrokeStrength * Color.W);
    FList.Begin_(Fnt.Glyphs[Ord('A')].Page, stCoverage, Blend, Stencil);
    for Li := 0 to Min(Lines.Count, MaxLines) - 1 do
    begin
      Cur := Lines[Li];
      Width := 0;
      for I := 1 to Length(Cur) do
        Width := Width + GlyphSkip(Cur[I]);
      Y := BoundsT + Li * LineSpacing;
      case Ed.Align of
        1: X := BoundsR - Width;
        2: X := (BoundsL + BoundsR - Width) * 0.5;
        else X := BoundsL;
      end;
      BaseLine := Y + Fnt.Ascender * GlyphScale;
      for I := 1 to Length(Cur) do
      begin
        C := Ord(Cur[I]);
        { a single leading space is skipped }
        if (C = 32) and (I = 2) then
          Continue;
        G := @Fnt.Glyphs[C];
        Skip := GlyphSkip(Cur[I]);
        if G^.Page <> nil then
        begin
          { +1: a half texel on each side for bilinear filtering }
          GW := G^.ImageWidth * GlyphScale + 1;
          GH := G^.ImageHeight * GlyphScale + 1;
          GY := BaseLine - G^.Top * GlyphScale;
          GX := X + G^.Left * GlyphScale;
          if T.Stroke then
            for K := 0 to 3 do
              RecordQuad(Mx, GX + StrokeX[K] * T.StrokeWeight * GlyphScale,
                GY + StrokeY[K] * T.StrokeWeight * GlyphScale,
                GX + StrokeX[K] * T.StrokeWeight * GlyphScale + GW,
                GY + StrokeY[K] * T.StrokeWeight * GlyphScale + GH,
                G^.S - 0.5 / PW, G^.T - 0.5 / PH, G^.S2 + 0.5 / PW, G^.T2 + 0.5 / PH, StrokeColor);
          RecordQuad(Mx, GX, GY, GX + GW, GY + GH,
            G^.S - 0.5 / PW, G^.T - 0.5 / PH, G^.S2 + 0.5 / PW, G^.T2 + 0.5 / PH, Color);
        end;
        X := X + Skip;
      end;
    end;
  finally
    Lines.Free;
  end;
end;

initialization
  MaterialImages := specialize TDictionary<String, TCastleImage>.Create;
finalization
  FreeAndNil(MaterialImages);
end.
