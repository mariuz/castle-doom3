{ Doom 3 images: finding the file of an image name (.tga, the dds/ copies,
  .png, .jpg) and running the image programs used by materials.

  Plain images go to Castle Game Engine directly as "d3fs:" URLs. Images that
  need processing are served by the "d3img:" protocol, whose path is the
  image program itself:

  - d3img:/normal/<program>  a tangent-space normal map in CGE's convention.
    Doom 3 normal maps have green pointing down the image (along +t), CGE
    wants it up the image, so green is inverted. heightmap(img, scale) is
    converted to a normal map (like R_HeightmapToNormalMap) and
    addnormals(a, b) adds two normal maps.
  - d3img:/color/<program>   makeIntensity, makeAlpha, invertColor...
    approximated by their source image.

  - d3img:/dds/<name>.dds  a plain color image from Doom 3's compressed copy
    dds/<name>.dds (DXT1 or DXT3, uploaded to the GPU as it is: a sixth or
    a quarter of the memory of the TGA, and no decoding), like Doom 3's
    image_usePrecompressedTextures; its TGA when the copy isn't DXT
    (RXGB normal maps).

  Processed images are encoded as uncompressed TGA (fast to write and read). }
unit Doom3Images;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes,
  CastleImages, CastleVectors;

type
  TD3ImageKind = (ikColor, ikNormal);

{ URL of the image file for an image name, '' when there is none.
  Tries the name, then <name>.tga, dds/<name>.dds, <name>.dds, .png, .jpg. }
function FindImageFile(const AName: String; const AllowDds: Boolean = True): String;

{ Texture URL for a material image program; '' when the image is missing or
  means "nothing" (_flat, _white, _default for normal maps...). }
function ImageProgramUrl(const AProgram: String; const Kind: TD3ImageKind): String;

{ Evaluate an image program to an image (caller frees), nil if missing. }
function EvaluateImageProgram(const AProgram: String; const Kind: TD3ImageKind): TCastleImage;

procedure RegisterImageProtocol;

var
  { Plain color images come from their dds/ copies (console
    image_usePrecompressedTextures, env CD3_PRECOMPRESSED=0 turns it off);
    for the materials made after a change. }
  UsePrecompressedImages: Boolean = True;
  { Normal maps from Doom 3's compressed copies too (its dds/ files of the
    bump image programs: "RXGB", DXT5 with x in the alpha channel; console
    image_useNormalCompression, env CD3_COMPRESSED_NORMALS=0 turns it off).
    Needs a CGE whose bump mapping can decode them (CGE change AH). }
  UseCompressedNormalMaps: Boolean = True;
  { normal maps made as compressed copies and from their images (counted
    by CompressedNormalUrl's callers) }
  NormalMapsCompressed, NormalMapsPlain: Integer;

{ This CGE's bump mapping can decode another channel layout (the
  bump_mapping_normal plug, CGE change AH, doom3-port). }
function CompressedNormalMapsAvailable: Boolean;

{ The dds/ file name of an image program's compressed copy, like
  idImage::ImageProgramStringToCompressedFileName (without "dds/" and
  ".dds"): "addnormals(a/b_local.tga,heightmap(a/b_h.tga,3))" is
  "addnormals/a/b_local heightmap  a b_h 3". }
function CompressedImageName(const AProgram: String): String;

{ The d3img: URL of a bump image program's compressed copy, '' when there
  is none (no dds/ file, not RXGB / DXT5 with mipmaps, a "highquality"
  image, off, no CGE support). Its texels are x in the alpha channel and
  y in the green one (flipped like our other normal maps): the appearance
  must decode them (CompressedNormalDecodeCode). }
function CompressedNormalUrl(const AProgram: String): String;

{ Doom 3 BFG: the d3img: URL of a diffuse map's own texels (Url is its
  ImageProgramUrl), '' when it isn't a YCoCg one (or has an alpha test
  version). They are YCoCg: a texture effect must decode them
  (BfgYCoCgDecodeCode). Encoded again as DXT1 (d3img:/bfgdds/) they get
  coarse, with green and pink grain up close. Env CD3_BFG_YCOCG=0: '' }
function BfgYCoCgUrl(const Url: String): String;

{ Doom 3 BFG: the URL of the plain version (TD_DEFAULT) of an image whose
  ImageProgramUrl is Url, for a stage that isn't lit (a maskcolor stage's
  alpha: hell's lava rocks); Url itself otherwise. The diffuse version a
  plain URL gets first is YCoCg and loses the image's alpha. Env
  CD3_BFG_PLAIN_IMAGES=0: Url. }
function BfgPlainUrl(const Url: String): String;

const
  { the fragment shader code of a texture's Effect that decodes it, Doom 3
    BFG's ConvertYCoCgToRGB }
  BfgYCoCgDecodeCode =
    'void PLUG_texture_color(inout vec4 c, const in sampler2D t, const in vec4 at)' + LineEnding +
    '{' + LineEnding +
    '  float s = 1.0 / (c.b * 31.875 + 1.0);' + LineEnding +
    '  vec2 o = (c.rg - vec2(0.50196078)) * s;' + LineEnding +
    '  c = vec4(clamp(vec3(c.a + o.x - o.y, c.a + o.y, c.a - o.x - o.y), 0.0, 1.0), 1.0);' + LineEnding +
    '}' + LineEnding;
  { the fragment shader code of an Effect that decodes such a normal map }
  CompressedNormalDecodeCode =
    'void PLUG_bump_mapping_normal(inout vec3 normal_tangent, const in vec4 normal_texel)' + LineEnding +
    '{' + LineEnding +
    '  vec2 xy = normal_texel.ag * 2.0 - vec2(1.0);' + LineEnding +
    '  normal_tangent = vec3(xy, sqrt(max(1.0 - dot(xy, xy), 0.0)));' + LineEnding +
    '}';

{ Simple uncompressed TGA writer (bottom-up rows, matching CGE images). }
procedure SaveTga(const Image: TCastleImage; const Stream: TStream);

implementation

uses
  Math, MD5,
  CastleDownload, CastleLog, CastleUriUtils, CastleTimeUtils, CastleRenderOptions,
  Doom3Files, Doom3Bfg, Doom3Lexer, Doom3Decls;

{ Disk cache ----------------------------------------------------------------- }

{ Images that took long to make (image programs: a normal map from a height
  map, BFG's YCoCg diffuse maps encoded again) are kept on disk, in
  %LOCALAPPDATA%\castle-doom3\cache\images, under a hash of their d3img:
  path, the mounted data (each archive's name, size and date) and the
  exe's date (a new build may make them differently). Env
  CD3_IMAGE_DISK_CACHE=0 turns it off. }
const
  DiskCacheMinSeconds = 0.005;
  DiskCacheMaxBytes = Int64(2) * 1024 * 1024 * 1024;
var
  DiskCacheChecked: Boolean;
  DiskCacheDir: String;
  DiskCacheBytes: Int64;
  DiskCacheFs: TDoom3FileSystem;
  DiskCacheFsSources: Integer;
  DiskCacheSignature: String;

{ The cache directory, '' when the cache is off. }
function DiskCacheDirectory: String;
var
  Base: String;
  Info: TSearchRec;
begin
  if not DiskCacheChecked then
  begin
    DiskCacheChecked := True;
    DiskCacheDir := '';
    if GetEnvironmentVariable('CD3_IMAGE_DISK_CACHE') = '0' then
      Exit('');
    Base := GetEnvironmentVariable('LOCALAPPDATA');
    if Base = '' then
      Base := GetTempDir(False);
    DiskCacheDir := IncludeTrailingPathDelimiter(Base) + 'castle-doom3' + PathDelim + 'cache' +
      PathDelim + 'images' + PathDelim;
    if not ForceDirectories(DiskCacheDir) then
    begin
      DiskCacheDir := '';
      Exit('');
    end;
    DiskCacheBytes := 0;
    if FindFirst(DiskCacheDir + '*', faAnyFile, Info) = 0 then
    begin
      repeat
        DiskCacheBytes := DiskCacheBytes + Info.Size;
      until FindNext(Info) <> 0;
      FindClose(Info);
    end;
  end;
  Result := DiskCacheDir;
end;

function DiskCacheFileName(const Path: String): String;
begin
  Result := DiskCacheDirectory;
  if (Result = '') or (D3Fs = nil) then
    Exit('');
  if (DiskCacheFs <> D3Fs) or (DiskCacheFsSources <> D3Fs.SourceCount) then
  begin
    DiskCacheFs := D3Fs;
    DiskCacheFsSources := D3Fs.SourceCount;
    DiskCacheSignature := D3Fs.Signature + ParamStr(0) + ' ' + IntToStr(FileAge(ParamStr(0)));
  end;
  Result := Result + MD5Print(MD5String(DiskCacheSignature + #10 + Path));
  { what the handler serves: a DDS of BFG's images, else a TGA }
  if (Copy(Path, 1, 7) = 'bfgdds/') or (Copy(Path, 1, 9) = 'bfgplain/') then
    Result := Result + '.dds'
  else
    Result := Result + '.tga';
end;

{ The cached file of Path, nil when there is none. }
function DiskCacheGet(const Path: String): TStream;
var
  FileName: String;
begin
  Result := nil;
  FileName := DiskCacheFileName(Path);
  if (FileName = '') or not FileExists(FileName) then
    Exit;
  try
    Result := TMemoryStream.Create;
    TMemoryStream(Result).LoadFromFile(FileName);
    Inc(ProfileDiskCacheReads);
  except
    FreeAndNil(Result);
  end;
end;

{ Keeps S (its whole content) for Path when it took Seconds or more to
  make. Written to another name first: two games may run at once. }
procedure DiskCachePut(const Path: String; const S: TMemoryStream; const Seconds: Double);
var
  FileName, Temp: String;
begin
  if Seconds < DiskCacheMinSeconds then
    Exit;
  FileName := DiskCacheFileName(Path);
  if (FileName = '') or (DiskCacheBytes + S.Size > DiskCacheMaxBytes) then
    Exit;
  Temp := FileName + '.' + IntToStr(GetProcessID) + '.tmp';
  try
    S.SaveToFile(Temp);
    if not RenameFile(Temp, FileName) then
      DeleteFile(Temp)
    else
    begin
      DiskCacheBytes := DiskCacheBytes + S.Size;
      Inc(ProfileDiskCacheWrites);
    end;
  except
    on E: Exception do
      DeleteFile(Temp);
  end;
  S.Position := 0;
end;

var
  ProtocolRegistered: Boolean;

function StripExt(const S: String): String;
var
  Ext: String;
begin
  Ext := LowerCase(ExtractFileExt(S));
  if (Ext = '.tga') or (Ext = '.dds') or (Ext = '.png') or (Ext = '.jpg') or (Ext = '.pcx') then
    Result := Copy(S, 1, Length(S) - Length(Ext))
  else
    Result := S;
end;

function FindImageFile(const AName: String; const AllowDds: Boolean): String;
var
  Base: String;
begin
  Base := NormalizeD3Path(StripExt(AName));
  if Base = '' then
    Exit('');
  if D3Fs.FileExists(Base + '.tga') then
    Exit(Base + '.tga');
  if D3Fs.FileExists(Base + '.png') then
    Exit(Base + '.png');
  if D3Fs.FileExists(Base + '.jpg') then
    Exit(Base + '.jpg');
  if AllowDds then
  begin
    if D3Fs.FileExists('dds/' + Base + '.dds') then
      Exit('dds/' + Base + '.dds');
    if D3Fs.FileExists(Base + '.dds') then
      Exit(Base + '.dds');
  end;
  Result := '';
end;

function IsBuiltinImage(const S: String): Boolean; forward;

function CompressedNormalMapsAvailable: Boolean;
begin
  Result := {$if declared(BumpMappingNormalPlug)} True {$else} False {$endif};
end;

function CompressedImageName(const AProgram: String): String;
var
  S: String;
  I, Depth: Integer;
  C: Char;
begin
  { Doom 3 builds the program's name from its tokens (names and numbers
    after a space, "(" "," ")" without one) and takes ".tga" out; then
    "/" and "(" are directories for the first 4, spaces after; a space
    right after a "/" is left out, "," and ")" too; other characters a file
    name can't have are "_" }
  S := StringReplace(LowerCase(AProgram), '.tga', '', [rfReplaceAll]);
  S := StringReplace(S, ' ', '', [rfReplaceAll]);
  S := StringReplace(S, '\', '/', [rfReplaceAll]);
  Result := '';
  Depth := 0;
  for I := 1 to Length(S) do
  begin
    C := S[I];
    case C of
      '/', '(':
        begin
          if Depth < 4 then
          begin
            Result := Result + '/';
            Inc(Depth);
          end else
          begin
            Result := Result + ' ';
            { the space before the token after a "(" stays }
            if C = '(' then
              Result := Result + ' ';
          end;
        end;
      ',': Result := Result + ' ';
      ')': ;
      '<', '>', ':', '|', '"', '.': Result := Result + '_';
      else Result := Result + C;
    end;
  end;
end;

var
  { CompressedNormalUrl's answers by program }
  CompressedNormalCache: TStringList;
  CompressedNormalEnv: Integer = -1;
  { BfgYCoCgUrl's answers by URL (Objects: nil is no) }
  BfgYCoCgCache: TStringList;
  BfgYCoCgEnv: Integer = -1;

function BfgProgramName(const AProgram: String): String; forward;
function IsPlainName(const S: String): Boolean; forward;

const
  { Doom3Files' prefix of the generated images }
  BfgGeneratedImages = 'generated/images/';

{ Doom 3 BFG: the generated bump map version (usage TD_BUMP, "0300") of a
  bump image or image program, '' when there is none. }
function BfgNormalGenPath(const AProgram: String): String;
var
  Key: String;
begin
  if IsPlainName(AProgram) then
    Key := NormalizeD3Path(StripExt(AProgram))
  else
    Key := BfgProgramName(AProgram);
  Result := BfgGeneratedImages + Key + '#__0300.bimage';
  if not D3Fs.FileExists(Result) then
    Result := '';
end;

{ Doom 3 BFG: the bump map's .bimage is a DXT5 normal map with mipmaps
  that BfgCompressedDds takes. }
function BfgNormalCompressed(const AProgram: String): Boolean;
var
  GenPath: String;
  Data: TStream;
  Dds: TMemoryStream;
begin
  Result := False;
  GenPath := BfgNormalGenPath(AProgram);
  if GenPath = '' then
    Exit;
  Data := D3Fs.OpenFile(GenPath);
  if Data = nil then
    Exit;
  try
    Dds := BfgCompressedDds(Data, nil, True);
    Result := Dds <> nil;
    Dds.Free;
  finally
    Data.Free;
  end;
end;

function CompressedNormalUrl(const AProgram: String): String;
var
  I: Integer;
  FileName, Four: String;
  Stream: TStream;
  Header: array [0..127] of Byte;
begin
  Result := '';
  if CompressedNormalEnv < 0 then
  begin
    CompressedNormalEnv := Ord(GetEnvironmentVariable('CD3_COMPRESSED_NORMALS') <> '0');
    if CompressedNormalEnv = 0 then
      UseCompressedNormalMaps := False;
  end;
  if (AProgram = '') or IsBuiltinImage(AProgram) or (not UseCompressedNormalMaps) or
     (not UsePrecompressedImages) or (not CompressedNormalMapsAvailable) then
    Exit;
  if CompressedNormalCache = nil then
  begin
    CompressedNormalCache := TStringList.Create;
    CompressedNormalCache.Sorted := True;
    CompressedNormalCache.CaseSensitive := True;
  end;
  I := CompressedNormalCache.IndexOfName(AProgram);
  if I >= 0 then
    Exit(CompressedNormalCache.ValueFromIndex[I]);
  if D3Fs.IsBfg then
  begin
    { the generated bump map, what Doom 3 BFG draws (highquality or not) }
    if BfgNormalCompressed(AProgram) then
      Result := 'd3img:/bfgnormaldds/' + AProgram + '.dds';
  end else
  if not Decls.IsHighQualityImage(AProgram) then
  begin
    FileName := 'dds/' + CompressedImageName(AProgram) + '.dds';
    Stream := D3Fs.OpenFile(FileName);
    if Stream <> nil then
    try
      if (Stream.Read(Header, SizeOf(Header)) = SizeOf(Header)) and
         (Header[0] = Ord('D')) and (Header[1] = Ord('D')) and (Header[2] = Ord('S')) and
         ((Header[80] and 4) <> 0) and (PCardinal(@Header[28])^ > 1) then
      begin
        SetString(Four, PChar(@Header[84]), 4);
        if (Four = 'RXGB') or (Four = 'DXT5') then
          { ending with .dds: CGE reads a composite image with mipmaps }
          Result := 'd3img:/normaldds/' + AProgram + '.dds';
      end;
    finally
      Stream.Free;
    end;
  end;
  CompressedNormalCache.Add(AProgram + '=' + Result);
end;

const
  BfgDdsPrefix = 'd3img:/bfgdds/';

function BfgYCoCgUrl(const Url: String): String;
var
  Name, GenPath, CoveragePath: String;
  I, Face: Integer;
  Camera: Boolean;
  Data: TStream;
  Dds: TMemoryStream;
begin
  Result := '';
  if BfgYCoCgEnv < 0 then
    BfgYCoCgEnv := Ord(GetEnvironmentVariable('CD3_BFG_YCOCG') <> '0');
  if (BfgYCoCgEnv = 0) or (Copy(Url, 1, Length(BfgDdsPrefix)) <> BfgDdsPrefix) then
    Exit;
  if BfgYCoCgCache = nil then
  begin
    BfgYCoCgCache := TStringList.Create;
    BfgYCoCgCache.Sorted := True;
    BfgYCoCgCache.CaseSensitive := True;
  end;
  I := BfgYCoCgCache.IndexOf(Url);
  if I < 0 then
  begin
    Name := StripExt(Copy(Url, Length(BfgDdsPrefix) + 1, MaxInt));
    Dds := nil;
    if D3Fs.BfgImage(Name, GenPath, CoveragePath, Face, Camera) and (Face = 0) and
       not Camera and (CoveragePath = '') then
    begin
      Data := D3Fs.OpenFile(GenPath);
      if Data <> nil then
      try
        Dds := BfgCompressedDds(Data, nil, False, True);
      finally
        Data.Free;
      end;
    end;
    I := BfgYCoCgCache.AddObject(Url, TObject(PtrUInt(Ord(Dds <> nil))));
    Dds.Free;
  end;
  if BfgYCoCgCache.Objects[I] <> nil then
    Result := 'd3img:/bfgycocg/' + Copy(Url, Length(BfgDdsPrefix) + 1, MaxInt);
end;

{ A bump image's compressed copy for CGE: the RXGB file as DXT5 (the same
  data), the green of every block's two colors flipped (y, like the green
  flip of our other normal maps; the 4 colors of a block are between its
  two, so they all flip). }
function ReadNormalDds(const AProgram: String; out MimeType: String): TStream;
var
  Src: TStream;
  Mem: TMemoryStream;
  P: PByte;
  W, H, Mips, Level, Blocks, B: Integer;
  Offset: Int64;
  C: PWord;
begin
  Src := D3Fs.OpenFile('dds/' + CompressedImageName(AProgram) + '.dds');
  if Src = nil then
    raise EFOpenError.Create('Cannot read Doom 3 compressed normal map: ' + AProgram);
  Mem := TMemoryStream.Create;
  try
    try
      Mem.CopyFrom(Src, 0);
    finally
      Src.Free;
    end;
    if Mem.Size < 128 + 16 then
      raise EFOpenError.Create('Doom 3 compressed normal map too short: ' + AProgram);
    P := Mem.Memory;
    H := PCardinal(P + 12)^;
    W := PCardinal(P + 16)^;
    Mips := Max(1, PCardinal(P + 28)^);
    { FourCC: DXT5 }
    P[84] := Ord('D'); P[85] := Ord('X'); P[86] := Ord('T'); P[87] := Ord('5');
    Offset := 128;
    for Level := 0 to Mips - 1 do
    begin
      Blocks := Max(1, (W + 3) div 4) * Max(1, (H + 3) div 4);
      if Offset + Int64(Blocks) * 16 > Mem.Size then
        Break;
      for B := 0 to Blocks - 1 do
      begin
        { a DXT5 block: 8 bytes of alpha, 2 colors (5:6:5), 4 bytes of indexes }
        C := PWord(P + Offset + B * 16 + 8);
        C^ := C^ xor $07E0;
        Inc(C);
        C^ := C^ xor $07E0;
      end;
      Inc(Offset, Int64(Blocks) * 16);
      W := Max(1, W div 2);
      H := Max(1, H div 2);
    end;
    Mem.Position := 0;
    MimeType := 'image/x-dds';
    Inc(ProfileDdsCount);
    Result := Mem;
  except
    Mem.Free;
    raise;
  end;
end;

function IsBuiltinImage(const S: String): Boolean;
begin
  Result := (S <> '') and (S[1] = '_');
end;

function IsPlainName(const S: String): Boolean;
begin
  Result := Pos('(', S) = 0;
end;

var
  { images reported missing (once each) }
  MissingImages: TStringList;

procedure ReportMissingImage(const AName, Why: String);
begin
  if MissingImages = nil then
  begin
    MissingImages := TStringList.Create;
    MissingImages.Sorted := True;
    MissingImages.Duplicates := dupIgnore;
  end;
  if MissingImages.IndexOf(AName) >= 0 then
    Exit;
  MissingImages.Add(AName);
  WritelnLog('Doom3Images', 'Image %s: %s', [Why, AName]);
end;

function ImageProgramUrl(const AProgram: String; const Kind: TD3ImageKind): String;
var
  F: String;
begin
  Result := '';
  if (AProgram = '') or IsBuiltinImage(AProgram) then
    Exit;
  if Kind = ikNormal then
  begin
    { normal maps always need processing (green flip at least); DDS normal
      maps are compressed (often RXGB), so only uncompressed ones are used }
    if IsPlainName(AProgram) and (FindImageFile(AProgram, False) = '') then
    begin
      if FindImageFile(AProgram) <> '' then
        ReportMissingImage(AProgram, 'normal map only as DDS, not used')
      else
        ReportMissingImage(AProgram, 'not found');
      Exit;
    end;
    Result := 'd3img:/normal/' + AProgram;
  end
  else
  if IsPlainName(AProgram) then
  begin
    F := FindImageFile(AProgram);
    { Doom 3's compressed copy, unless a stage asked for full quality }
    if UsePrecompressedImages and (Copy(F, Length(F) - 3, 4) = '.tga') and
       not D3Fs.IsBfg and not Decls.IsHighQualityImage(AProgram) and
       D3Fs.FileExists('dds/' + StripExt(F) + '.dds') then
      { ending with .dds: CGE reads it as a composite image, with its
        mipmaps }
      Result := 'd3img:/dds/' + StripExt(F) + '.dds'
    else
    { Doom 3 BFG: its compressed .bimage as a DDS (ReadBfgDds) }
    if UsePrecompressedImages and D3Fs.IsBfg and (Copy(F, Length(F) - 3, 4) = '.tga') then
      Result := 'd3img:/bfgdds/' + StripExt(F) + '.dds'
    else
    if F <> '' then
      Result := D3FsUrl(F)
    else
      ReportMissingImage(AProgram, 'not found');
  end else
    Result := 'd3img:/color/' + AProgram;
end;

function BfgPlainUrl(const Url: String): String;
begin
  Result := Url;
  if (Copy(Url, 1, Length(BfgDdsPrefix)) = BfgDdsPrefix) and
     (GetEnvironmentVariable('CD3_BFG_PLAIN_IMAGES') <> '0') then
    Result := 'd3img:/bfgplain/' + Copy(Url, Length(BfgDdsPrefix) + 1, MaxInt);
end;

function LoadPlain(const AName: String): TCastleImage;
var
  F: String;
  Loaded: TEncodedImage;
begin
  Result := nil;
  F := FindImageFile(AName, False);
  if F = '' then
    Exit;
  try
    Loaded := LoadEncodedImage(D3FsUrl(F));
    if Loaded is TCastleImage then
      Result := TCastleImage(Loaded)
    else
      Loaded.Free;
  except
    on E: Exception do
      WritelnWarning('Doom3Images', 'Cannot load "%s": %s', [F, E.Message]);
  end;
end;

{ A copy of any 8-bit image as RGB (grey is expanded, alpha dropped). }
function ToRGB(const Src: TCastleImage): TRGBImage;
var
  I, N: Integer;
  S, D: PByte;
  C: TVector4;
  X, Y: Integer;
begin
  Result := TRGBImage.Create(Src.Width, Src.Height);
  N := Src.Width * Src.Height;
  S := Src.RawPixels;
  D := Result.RawPixels;
  case Src.PixelSize of
    1: for I := 0 to N - 1 do
       begin
         D[0] := S[0]; D[1] := S[0]; D[2] := S[0];
         Inc(S); Inc(D, 3);
       end;
    2: for I := 0 to N - 1 do
       begin
         D[0] := S[0]; D[1] := S[0]; D[2] := S[0];
         Inc(S, 2); Inc(D, 3);
       end;
    3: Move(S^, D^, N * 3);
    4: for I := 0 to N - 1 do
       begin
         D[0] := S[0]; D[1] := S[1]; D[2] := S[2];
         Inc(S, 4); Inc(D, 3);
       end;
    else
      for Y := 0 to Src.Height - 1 do
        for X := 0 to Src.Width - 1 do
        begin
          C := Src.Colors[X, Y, 0];
          Result.Colors[X, Y, 0] := C;
        end;
  end;
end;

{ Doom 3 normal map -> CGE convention: green inverted (in place). }
procedure FlipGreen(const Img: TRGBImage);
var
  I: Integer;
  P: PByte;
begin
  P := Img.RawPixels;
  for I := 0 to Img.Width * Img.Height - 1 do
  begin
    P[1] := 255 - P[1];
    Inc(P, 3);
  end;
end;

procedure StoreNormal(const P: PByte; const NX, NY, NZ: Single);
var
  L2, K: Single;
begin
  L2 := NX * NX + NY * NY + NZ * NZ;
  if L2 < 1e-12 then
  begin
    P[0] := 128; P[1] := 128; P[2] := 255;
    Exit;
  end;
  { (n / |n| * 0.5 + 0.5) * 255, rounded: Trunc(x + 0.5) for x >= 0 is
    much faster than Round }
  K := 127.5 / Sqrt(L2);
  P[0] := Trunc(NX * K + 128.0);
  P[1] := Trunc(NY * K + 128.0);
  P[2] := Trunc(NZ * K + 128.0);
end;

{ heightmap(): like R_HeightmapToNormalMap, from the image's luminance. }
function HeightToNormal(const Src: TRGBImage; const Scale: Single): TRGBImage;
var
  W, H, X, Y, XL, XR: Integer;
  { heights * 3 (the sum of the channels), wrapping around the edges }
  Heights: array of Integer;
  Row, Down, Up: PInteger;
  P: PByte;
  S: Single;
begin
  W := Src.Width;
  H := Src.Height;
  SetLength(Heights, W * H);
  P := Src.RawPixels;
  for X := 0 to W * H - 1 do
  begin
    Heights[X] := P[0] + P[1] + P[2];
    Inc(P, 3);
  end;
  S := Scale / 256 / 3;
  Result := TRGBImage.Create(W, H);
  P := Result.RawPixels;
  for Y := 0 to H - 1 do
  begin
    Row := @Heights[Y * W];
    Down := @Heights[((Y + H - 1) mod H) * W];
    Up := @Heights[((Y + 1) mod H) * W];
    for X := 0 to W - 1 do
    begin
      if X = 0 then XL := W - 1 else XL := X - 1;
      if X = W - 1 then XR := 0 else XR := X + 1;
      { CGE images are bottom-to-top, so Y + 1 is up the image }
      StoreNormal(P, (Row[XL] - Row[XR]) * S, (Down[X] - Up[X]) * S, 1);
      Inc(P, 3);
    end;
  end;
end;

{ addnormals(): sums the slopes of two normal maps. }
function AddNormals(const A, B: TRGBImage): TRGBImage;
var
  I: Integer;
  PA, PB, D: PByte;
  AX, AY, AZ, BX, BY, BZ: Single;
begin
  if (B.Width <> A.Width) or (B.Height <> A.Height) then
    B.Resize(A.Width, A.Height);
  Result := TRGBImage.Create(A.Width, A.Height);
  PA := A.RawPixels;
  PB := B.RawPixels;
  D := Result.RawPixels;
  for I := 0 to A.Width * A.Height - 1 do
  begin
    AX := PA[0] * (1 / 127.5) - 1; AY := PA[1] * (1 / 127.5) - 1; AZ := PA[2] * (1 / 127.5) - 1;
    BX := PB[0] * (1 / 127.5) - 1; BY := PB[1] * (1 / 127.5) - 1; BZ := PB[2] * (1 / 127.5) - 1;
    StoreNormal(D, AX + BX, AY + BY, AZ * BZ);
    Inc(PA, 3); Inc(PB, 3); Inc(D, 3);
  end;
end;

{ Color's pixels with Alpha's alpha (its brightness without an alpha
  channel), Alpha sampled at the same relative place. }
function AlphaFrom(const Color, Alpha: TCastleImage): TRGBAlphaImage;
var
  X, Y, AX, AY: Integer;
  C, A: TVector4;
begin
  Result := TRGBAlphaImage.Create(Color.Width, Color.Height);
  for Y := 0 to Color.Height - 1 do
    for X := 0 to Color.Width - 1 do
    begin
      C := Color.Colors[X, Y, 0];
      AX := Min(Alpha.Width - 1, X * Alpha.Width div Max(1, Color.Width));
      AY := Min(Alpha.Height - 1, Y * Alpha.Height div Max(1, Color.Height));
      A := Alpha.Colors[AX, AY, 0];
      if Alpha.HasAlpha then
        C.W := A.W
      else
        C.W := (A.X + A.Y + A.Z) / 3;
      Result.Colors[X, Y, 0] := C;
    end;
end;

{ The image turned for a cube face: bit 1 flips it left to right, bit 2
  top to bottom, bit 4 transposes it (rows become columns), in that order
  (Doom 3's R_HorizontalFlip, R_VerticalFlip, R_RotatePic). }
procedure TintImage(const Image: TCastleImage; const Tint: TVector3);
var
  X, Y, K: Integer;
  P: PByteArray;
begin
  if not ((Image is TRGBImage) or (Image is TRGBAlphaImage)) then
    Exit;
  for Y := 0 to Image.Height - 1 do
    for X := 0 to Image.Width - 1 do
    begin
      P := PByteArray(Image.PixelPtr(X, Y));
      for K := 0 to 2 do
        P^[K] := Round(EnsureRange(P^[K] * Tint.Data[K], 0, 255));
    end;
end;

function CubeFace(const Image: TCastleImage; const Transform: Integer): TCastleImage;
var
  X, Y, SX, SY, W, H: Integer;
begin
  W := Image.Width;
  H := Image.Height;
  if (Transform and 4) <> 0 then
    Result := TCastleImageClass(Image.ClassType).Create(H, W)
  else
    Result := TCastleImageClass(Image.ClassType).Create(W, H);
  for Y := 0 to Result.Height - 1 do
    for X := 0 to Result.Width - 1 do
    begin
      if (Transform and 4) <> 0 then
      begin
        SX := Y;
        SY := X;
      end else
      begin
        SX := X;
        SY := Y;
      end;
      if (Transform and 1) <> 0 then
        SX := W - 1 - SX;
      if (Transform and 2) <> 0 then
        SY := H - 1 - SY;
      Result.Colors[X, Y, 0] := Image.Colors[SX, SY, 0];
    end;
end;

function Evaluate(const Lexer: TDoom3Lexer; const Kind: TD3ImageKind): TCastleImage;
var
  Func: String;
  A, B: TCastleImage;
  Scale: Single;
  Tint: TVector3;
begin
  Result := nil;
  Func := Lexer.NextStr;
  if Lexer.Check('(') then
  begin
    Func := LowerCase(Func);
    if Func = 'heightmap' then
    begin
      A := Evaluate(Lexer, ikColor);
      Scale := 1;
      if Lexer.Check(',') then
        Scale := Lexer.ReadFloat;
      Lexer.Check(')');
      if A <> nil then
      try
        B := ToRGB(A);
        try
          Result := HeightToNormal(TRGBImage(B), Scale);
        finally
          B.Free;
        end;
      finally
        A.Free;
      end;
    end else
    if Func = 'castlecubeface' then
    begin
      { (this port's) castlecubeface( transform, image ): a camera cube
        map's face flipped / transposed for CGE's background (CubeFace),
        or castlecubeface( transform, image, r, g, b ) times a color }
      Scale := Lexer.ReadFloat;
      Lexer.Check(',');
      A := Evaluate(Lexer, Kind);
      Tint := Vector3(1, 1, 1);
      if Lexer.Check(',') then
      begin
        Tint.X := Lexer.ReadFloat;
        Lexer.Check(',');
        Tint.Y := Lexer.ReadFloat;
        Lexer.Check(',');
        Tint.Z := Lexer.ReadFloat;
      end;
      Lexer.Check(')');
      if A <> nil then
      begin
        Result := CubeFace(A, Round(Scale));
        if not TVector3.PerfectlyEquals(Tint, Vector3(1, 1, 1)) then
          TintImage(Result, Tint);
        A.Free;
      end;
    end else
    if Func = 'castlealphafrom' then
    begin
      { (this port's) the first image's colors with the second's alpha (or
        brightness): a burn-away skin alpha tested by its dissolve map }
      A := Evaluate(Lexer, ikColor);
      B := nil;
      if Lexer.Check(',') then
        B := Evaluate(Lexer, ikColor);
      Lexer.Check(')');
      if (A <> nil) and (B <> nil) then
      begin
        Result := AlphaFrom(A, B);
        A.Free;
        B.Free;
      end else
      begin
        Result := A;
        B.Free;
      end;
    end else
    if Func = 'addnormals' then
    begin
      A := Evaluate(Lexer, ikNormal);
      B := nil;
      if Lexer.Check(',') then
        B := Evaluate(Lexer, ikNormal);
      Lexer.Check(')');
      if (A <> nil) and (B <> nil) then
      begin
        Result := AddNormals(TRGBImage(A), TRGBImage(B));
        A.Free;
        B.Free;
      end else
      if A <> nil then
        Result := A
      else
        Result := B;
    end else
    begin
      { makeIntensity, makeAlpha, downsize, scale, invertAlpha, invertColor,
        smoothNormals...: use the first argument }
      Result := Evaluate(Lexer, Kind);
      while not Lexer.AtEnd and not Lexer.Check(')') do
        Lexer.NextStr;
    end;
  end else
  begin
    if IsBuiltinImage(Func) then
      Exit(nil);
    A := LoadPlain(Func);
    if (A <> nil) and (Kind = ikNormal) then
    begin
      Result := ToRGB(A);
      A.Free;
      FlipGreen(TRGBImage(Result));
    end else
      Result := A;
  end;
end;

{ Doom 3 BFG: the image for a name without extension from its .bimage. }
function LoadBfgImage(const AName: String): TCastleImage;
var
  GenPath, CoveragePath: String;
  Face: Integer;
  Camera: Boolean;
  Data, Coverage: TStream;
begin
  Result := nil;
  if not D3Fs.BfgImage(AName, GenPath, CoveragePath, Face, Camera) then
    Exit;
  Data := D3Fs.OpenFile(GenPath);
  if Data = nil then
    Exit;
  Coverage := nil;
  try
    if CoveragePath <> '' then
      Coverage := D3Fs.OpenFile(CoveragePath);
    Result := BfgDecodeImage(Data, Face, Camera, Coverage);
    if Result = nil then
      WritelnWarning('Doom3Images', 'Cannot decode "%s"', [GenPath]);
  finally
    Data.Free;
    Coverage.Free;
  end;
end;

{ Doom 3 BFG has the results of image programs, named after them:
  "addnormals(a, heightmap(b, 4))" is generated/images/addnormals/a/
  heightmap/b/4 (idBinaryImage::GetGeneratedFileName). }
function BfgProgramName(const AProgram: String): String;
begin
  Result := LowerCase(AProgram);
  Result := StringReplace(Result, ' ', '', [rfReplaceAll]);
  Result := StringReplace(Result, '.tga', '', [rfReplaceAll]);
  Result := StringReplace(Result, '(', '/', [rfReplaceAll]);
  Result := StringReplace(Result, ',', '/', [rfReplaceAll]);
  Result := StringReplace(Result, ')', '', [rfReplaceAll]);
end;

{ BfgConvertHook: the .tga an image name stands for, or the .wav of a
  sound, made from the generated binary. }
function BfgConvert(const APath: String): TStream;
var
  Ext: String;
  Img: TCastleImage;
  Gen: TStream;
begin
  Result := nil;
  Ext := ExtractFileExt(APath);
  if Ext = '.tga' then
  begin
    Img := LoadBfgImage(ChangeFileExt(APath, ''));
    if Img = nil then
      Exit;
    try
      Result := TMemoryStream.Create;
      SaveTga(Img, Result);
      Result.Position := 0;
    finally
      Img.Free;
    end;
  end else
  if Ext = '.wav' then
  begin
    Gen := D3Fs.OpenGenerated(APath);
    if Gen = nil then
      Exit;
    try
      Result := BfgDecodeSound(Gen);
      if Result = nil then
        WritelnWarning('Doom3Images', 'Cannot decode the sound "%s"', [APath]);
    finally
      Gen.Free;
    end;
  end;
end;

function EvaluateImageProgram(const AProgram: String; const Kind: TD3ImageKind): TCastleImage;
var
  Lexer: TDoom3Lexer;
  A: TCastleImage;
begin
  if D3Fs.IsBfg and not IsPlainName(AProgram) then
  begin
    A := LoadBfgImage(BfgProgramName(AProgram));
    if A <> nil then
    begin
      if Kind = ikNormal then
      begin
        Result := ToRGB(A);
        A.Free;
        FlipGreen(TRGBImage(Result));
      end else
        Result := A;
      Exit;
    end;
  end;
  Lexer := TDoom3Lexer.Create(AProgram);
  try
    Result := Evaluate(Lexer, Kind);
  finally
    Lexer.Free;
  end;
end;

function ToByte(const F: Single): Byte;
begin
  if F <= 0 then
    Result := 0
  else
  if F >= 1 then
    Result := 255
  else
    Result := Round(F * 255);
end;

procedure SaveTga(const Image: TCastleImage; const Stream: TStream);
var
  Header: array [0..17] of Byte;
  X, Y, Bpp: Integer;
  C: TVector4;
  Row: TBytes;
  Src: PByte;
begin
  if Image.HasAlpha then
    Bpp := 4
  else
    Bpp := 3;
  FillChar(Header, SizeOf(Header), 0);
  Header[2] := 2; { uncompressed true colour }
  Header[12] := Image.Width and $FF;
  Header[13] := Image.Width shr 8;
  Header[14] := Image.Height and $FF;
  Header[15] := Image.Height shr 8;
  Header[16] := Bpp * 8;
  if Bpp = 4 then
    Header[17] := 8; { alpha bits, origin bottom-left }
  Stream.WriteBuffer(Header, SizeOf(Header));
  SetLength(Row, Image.Width * Bpp);
  for Y := 0 to Image.Height - 1 do
  begin
    if Image.PixelSize = Cardinal(Bpp) then
    begin
      { RGB(A) bytes -> BGR(A) }
      Src := Image.RowPtr(Y);
      for X := 0 to Image.Width - 1 do
      begin
        Row[X * Bpp + 0] := Src[X * Bpp + 2];
        Row[X * Bpp + 1] := Src[X * Bpp + 1];
        Row[X * Bpp + 2] := Src[X * Bpp + 0];
        if Bpp = 4 then
          Row[X * Bpp + 3] := Src[X * Bpp + 3];
      end;
    end else
      for X := 0 to Image.Width - 1 do
      begin
        C := Image.Colors[X, Y, 0];
        Row[X * Bpp + 0] := ToByte(C.Z);
        Row[X * Bpp + 1] := ToByte(C.Y);
        Row[X * Bpp + 2] := ToByte(C.X);
        if Bpp = 4 then
          Row[X * Bpp + 3] := ToByte(C.W);
      end;
    if Length(Row) > 0 then
      Stream.WriteBuffer(Row[0], Length(Row));
  end;
end;

{ The dds/ copy of a plain image when it is DXT1, DXT3 or DXT5 with
  mipmaps (what CGE uploads compressed), else its TGA. }
function ReadDds(const Base: String; out MimeType: String): TStream;
const
  { DDS header: "DDS ", then the pixel format's flags at 80, its FourCC
    at 84 }
  DdpfFourCC = 4;
var
  Stream: TStream;
  Header: array [0..127] of Byte;
  Four: String;
  Img: TCastleImage;
begin
  Stream := D3Fs.OpenFile('dds/' + Base + '.dds');
  if Stream <> nil then
  begin
    if (Stream.Read(Header, SizeOf(Header)) = SizeOf(Header)) and
       (Header[0] = Ord('D')) and (Header[1] = Ord('D')) and (Header[2] = Ord('S')) and
       ((Header[80] and DdpfFourCC) <> 0) then
    begin
      SetString(Four, PChar(@Header[84]), 4);
      { with its mipmaps (at 28; GL can't make them for a compressed
        texture: one file of the 2004 data has none) }
      if ((Four = 'DXT1') or (Four = 'DXT3') or (Four = 'DXT5')) and
         (PCardinal(@Header[28])^ > 1) then
      begin
        Stream.Position := 0;
        MimeType := 'image/x-dds';
        Inc(ProfileDdsCount);
        Exit(Stream);
      end;
    end;
    Stream.Free;
  end;
  { RXGB (a normal map's swizzle) or uncompressed: the TGA, as an
    uncompressed DDS (the URL ends with .dds, so CGE reads a DDS) }
  Inc(ProfileDdsFallbackCount);
  Img := LoadPlain(Base);
  if Img = nil then
    raise EFOpenError.Create('Cannot read Doom 3 image: ' + Base);
  try
    Result := TMemoryStream.Create;
    SaveImage(Img, 'image/x-dds', Result);
    Result.Position := 0;
  finally
    Img.Free;
  end;
  MimeType := 'image/x-dds';
end;

{ Doom 3 BFG: a plain image's .bimage as a compressed DDS with its mipmaps
  when it is DXT (BfgCompressedDds), else its pixels as an uncompressed
  DDS. With YCoCg the diffuse map's own texels (BfgYCoCgUrl checked it). }
function ReadBfgDds(const Base: String; out MimeType: String;
  const YCoCg: Boolean = False; const PreferPlain: Boolean = False): TStream;
var
  GenPath, CoveragePath: String;
  Face: Integer;
  Camera: Boolean;
  Data, Coverage: TStream;
  Img: TCastleImage;
begin
  MimeType := 'image/x-dds';
  if D3Fs.BfgImage(Base, GenPath, CoveragePath, Face, Camera, PreferPlain) and (Face = 0) and not Camera then
  begin
    Data := D3Fs.OpenFile(GenPath);
    Coverage := nil;
    try
      if CoveragePath <> '' then
        Coverage := D3Fs.OpenFile(CoveragePath);
      if Data <> nil then
      begin
        Result := BfgCompressedDds(Data, Coverage, False, YCoCg);
        if Result <> nil then
        begin
          Inc(ProfileDdsCount);
          Exit;
        end;
      end;
    finally
      Data.Free;
      Coverage.Free;
    end;
  end;
  Inc(ProfileDdsFallbackCount);
  Img := LoadBfgImage(Base);
  if Img = nil then
    { a loose file, not a .bimage }
    Img := LoadPlain(Base);
  if Img = nil then
    raise EFOpenError.Create('Cannot read Doom 3 BFG image: ' + Base);
  try
    Result := TMemoryStream.Create;
    SaveImage(Img, 'image/x-dds', Result);
    Result.Position := 0;
  finally
    Img.Free;
  end;
end;

{ Doom 3 BFG: a bump map's .bimage as a DXT5 DDS for CGE, its green
  flipped (BfgCompressedDds with NormalMap; CompressedNormalUrl checked
  it). }
function ReadBfgNormalDds(const AProgram: String; out MimeType: String): TStream;
var
  GenPath: String;
  Data: TStream;
begin
  MimeType := 'image/x-dds';
  Result := nil;
  GenPath := BfgNormalGenPath(AProgram);
  if GenPath <> '' then
  begin
    Data := D3Fs.OpenFile(GenPath);
    try
      if Data <> nil then
        Result := BfgCompressedDds(Data, nil, True);
    finally
      Data.Free;
    end;
  end;
  if Result = nil then
    raise EFOpenError.Create('Cannot read Doom 3 BFG compressed normal map: ' + AProgram);
  Inc(ProfileDdsCount);
end;

type
  THandler = class
    function Read(const Url: String; out MimeType: String): TStream;
  end;

var
  Handler: THandler;

{ Results of slow image programs (a normal map from a height map takes 10 to
  60 ms), kept as the TGA they were served as: a texture freed with its
  scene (a weapon's view model, a particle's quad) and needed again isn't
  evaluated again. Only during play (the load reads each once); the oldest
  go first over ImageCacheMaxBytes. }
const
  ImageCacheMinSeconds = 0.005;
  ImageCacheMaxBytes = 64 * 1024 * 1024;
var
  ImageCacheKeys: TStringList;
  ImageCacheData: array of TBytes;
  ImageCacheBytes: Int64;

function ImageCacheGet(const Path: String): TStream;
var
  I: Integer;
begin
  Result := nil;
  if ImageCacheKeys = nil then
    Exit;
  I := ImageCacheKeys.IndexOf(Path);
  if I < 0 then
    Exit;
  Result := TBytesStream.Create(Copy(ImageCacheData[PtrInt(ImageCacheKeys.Objects[I])]));
end;

procedure ImageCachePut(const Path: String; const S: TMemoryStream);
var
  Slot: Integer;
begin
  if S.Size > ImageCacheMaxBytes div 4 then
    Exit;
  if ImageCacheKeys = nil then
    ImageCacheKeys := TStringList.Create;
  while (ImageCacheKeys.Count > 0) and (ImageCacheBytes + S.Size > ImageCacheMaxBytes) do
  begin
    Slot := PtrInt(ImageCacheKeys.Objects[0]);
    ImageCacheBytes := ImageCacheBytes - Length(ImageCacheData[Slot]);
    ImageCacheData[Slot] := nil;
    ImageCacheKeys.Delete(0);
  end;
  { a free slot, or a new one }
  Slot := 0;
  while (Slot < Length(ImageCacheData)) and (ImageCacheData[Slot] <> nil) do
    Inc(Slot);
  if Slot = Length(ImageCacheData) then
    SetLength(ImageCacheData, Slot + 1);
  SetLength(ImageCacheData[Slot], S.Size);
  Move(S.Memory^, ImageCacheData[Slot][0], S.Size);
  ImageCacheBytes := ImageCacheBytes + S.Size;
  ImageCacheKeys.AddObject(Path, TObject(PtrInt(Slot)));
end;

{ Counts an image read for the load profile; during play (ProfileLogReads)
  logs it: images loaded while playing stall the frame. }
procedure ImageRead(const Path: String; const Start: TTimerResult);
var
  Seconds: Double;
begin
  Seconds := TimerSeconds(Timer, Start);
  ProfileImageSeconds := ProfileImageSeconds + Seconds;
  if ProfileLogReads then
    WritelnLog('Doom3Images', 'Image during play: %s (%.3f s)', [Path, Seconds]);
end;

function THandler.Read(const Url: String; out MimeType: String): TStream;
var
  Path, Prog: String;
  Kind: TD3ImageKind;
  Img: TCastleImage;
  Start: TTimerResult;
begin
  Start := Timer;
  Inc(ProfileImageCount);
  Path := RawUriDecode(UriDeleteProtocol(Url));
  while (Path <> '') and (Path[1] = '/') do
    Delete(Path, 1, 1);
  if Copy(Path, 1, 4) = 'dds/' then
  begin
    Result := ReadDds(StripExt(Copy(Path, 5, MaxInt)), MimeType);
    ImageRead(Path, Start);
    Exit;
  end;
  if Copy(Path, 1, 10) = 'normaldds/' then
  begin
    Result := ReadNormalDds(StripExt(Copy(Path, 11, MaxInt)), MimeType);
    ImageRead(Path, Start);
    Exit;
  end;
  if Copy(Path, 1, 9) = 'bfgycocg/' then
  begin
    Result := ReadBfgDds(StripExt(Copy(Path, 10, MaxInt)), MimeType, True);
    ImageRead(Path, Start);
    Exit;
  end;
  if Copy(Path, 1, 13) = 'bfgnormaldds/' then
  begin
    Result := ReadBfgNormalDds(StripExt(Copy(Path, 14, MaxInt)), MimeType);
    ImageRead(Path, Start);
    Exit;
  end;
  if Copy(Path, 1, 9) = 'bfgplain/' then
  begin
    MimeType := 'image/x-dds';
    Result := DiskCacheGet(Path);
    if Result = nil then
    begin
      Result := ReadBfgDds(StripExt(Copy(Path, 10, MaxInt)), MimeType, False, True);
      if Result is TMemoryStream then
        DiskCachePut(Path, TMemoryStream(Result), TimerSeconds(Timer, Start));
    end;
    ImageRead(Path, Start);
    Exit;
  end;
  if Copy(Path, 1, 7) = 'bfgdds/' then
  begin
    MimeType := 'image/x-dds';
    Result := DiskCacheGet(Path);
    if Result = nil then
    begin
      Result := ReadBfgDds(StripExt(Copy(Path, 8, MaxInt)), MimeType);
      if Result is TMemoryStream then
        DiskCachePut(Path, TMemoryStream(Result), TimerSeconds(Timer, Start));
    end;
    ImageRead(Path, Start);
    Exit;
  end;
  if Copy(Path, 1, 7) = 'normal/' then
  begin
    Kind := ikNormal;
    Prog := Copy(Path, 8, MaxInt);
  end else
  begin
    Kind := ikColor;
    Prog := Copy(Path, Pos('/', Path) + 1, MaxInt);
  end;
  MimeType := 'image/x-tga';
  Result := ImageCacheGet(Path);
  if Result <> nil then
  begin
    Inc(ProfileImageCacheHits);
    ImageRead(Path + ' (cached)', Start);
    Exit;
  end;
  Result := DiskCacheGet(Path);
  if Result <> nil then
  begin
    ImageRead(Path + ' (disk cache)', Start);
    Exit;
  end;
  Img := EvaluateImageProgram(Prog, Kind);
  if Img = nil then
    raise EFOpenError.Create('Cannot evaluate Doom 3 image program: ' + Prog);
  try
    Result := TMemoryStream.Create;
    SaveTga(Img, Result);
    Result.Position := 0;
  finally
    Img.Free;
  end;
  DiskCachePut(Path, TMemoryStream(Result), TimerSeconds(Timer, Start));
  if ProfileLogReads and (TimerSeconds(Timer, Start) >= ImageCacheMinSeconds) then
    ImageCachePut(Path, TMemoryStream(Result));
  ImageRead(Path, Start);
end;

procedure RegisterImageProtocol;
begin
  if ProtocolRegistered then
    Exit;
  if Handler = nil then
    Handler := THandler.Create;
  RegisterUrlProtocol('d3img', @Handler.Read, nil);
  ProtocolRegistered := True;
end;

initialization
  BfgConvertHook := @BfgConvert;
finalization
  FreeAndNil(MissingImages);
  FreeAndNil(ImageCacheKeys);
  if ProtocolRegistered then
    UnregisterUrlProtocol('d3img');
  FreeAndNil(Handler);
end.
