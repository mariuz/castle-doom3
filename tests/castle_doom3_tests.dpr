{ Unit tests for Castle Doom 3's idTech 4 file parsers, using the bundled
  test PK4 (data/base/castle_doom3_test.pk4, made by tools/make_test_pk4.py).
  Exit code 0 = all passed. Run from this directory:
    castle-engine compile && ./castle-doom3-tests }
program castle_doom3_tests;

{$apptype console}
{$mode objfpc}{$H+}

uses
  {$ifdef UNIX} CThreads, {$endif}
  SysUtils, Classes, Math,
  CastleVectors, CastleLog, CastleImages, CastleQuaternions,
  Doom3Files, Doom3Bfg, Doom3Lexer, Doom3Decls, Doom3Images, Doom3Proc, Doom3MapFile, Doom3Md5,
  Doom3StaticModels, Doom3Level, Doom3Collision, Doom3Portals, Doom3Aas, Doom3Expressions, Doom3LightEffects, Doom3Gui,
  Doom3Materials, X3DNodes, X3DFields, Doom3World, CastleScene, Doom3Script, Doom3Camera, Doom3Efx, Doom3AF, Doom3Ragdoll, Doom3PlayerPhysics, Doom3EnvProbes, Doom3DebugDraw, Doom3Scene,
  Doom3Particles, Doom3Decals, Doom3Pda, Doom3Roq, Doom3Bink, Doom3HudGui, Doom3Swf, Doom3SwfMenu, Doom3Installs, Doom3DemoDownload, Doom3Settings, CastleKeysMouse, ZStream, Doom3Inflate, Doom3Vorbis, Doom3VorbisSound, CastleInternalSoundFile, CastleFilesUtils,
  CastleTransform, CastleUtils, CastleBoxes, CastleRenderOptions, CastleShapes, CastleDownload,
  CastleProjection;

var
  Passed, Failed: Integer;

procedure Check(const Condition: Boolean; const What: String);
begin
  if Condition then
    Inc(Passed)
  else
  begin
    Inc(Failed);
    Writeln('FAIL: ', What);
  end;
end;

procedure CheckEquals(const Expected, Actual: Int64; const What: String); overload;
begin
  Check(Expected = Actual, Format('%s: expected %d, got %d', [What, Expected, Actual]));
end;

procedure CheckEquals(const Expected, Actual: String; const What: String); overload;
begin
  Check(Expected = Actual, Format('%s: expected "%s", got "%s"', [What, Expected, Actual]));
end;

procedure CheckVec3(const Expected, Actual: TVector3; const What: String);
begin
  Check(TVector3.Equals(Expected, Actual, 0.01),
    Format('%s: expected %s, got %s', [What, Expected.ToString, Actual.ToString]));
end;

procedure CheckNear(const Expected, Actual: Single; const What: String; const Eps: Single = 0.01);
begin
  Check(Abs(Expected - Actual) <= Eps, Format('%s: expected %.4f, got %.4f', [What, Expected, Actual]));
end;

procedure CheckVectorNear(const Expected, Actual: TVector3; const What: String; const Eps: Single = 0.01);
begin
  Check(TVector3.Equals(Expected, Actual, Eps), Format('%s: expected %s, got %s',
    [What, Expected.ToString, Actual.ToString]));
end;

procedure TestLexer;
var
  L: TDoom3Lexer;
  V: array [0..2] of Single;
begin
  L := TDoom3Lexer.Create(
    'model { "_area0" // comment' + LineEnding +
    '/* block' + LineEnding + 'comment */ 3 ( 1.5 -2 1e-005 ) textures/a_b/c.tga' + LineEnding +
    'heightmap(x.tga, 4) - 5 }');
  try
    CheckEquals('model', L.NextStr, 'lexer: name');
    CheckEquals('{', L.NextStr, 'lexer: punctuation');
    CheckEquals('_area0', L.NextStr, 'lexer: quoted string');
    Check(L.WasQuoted, 'lexer: WasQuoted');
    CheckEquals('3', L.Peek, 'lexer: peek skips comments');
    CheckEquals(3, L.ReadInt, 'lexer: int');
    L.ReadVector(@V[0], 3);
    CheckNear(1.5, V[0], 'lexer: vector x');
    CheckNear(-2, V[1], 'lexer: negative number');
    CheckNear(0.00001, V[2], 'lexer: exponent', 1e-7);
    CheckEquals('textures/a_b/c.tga', L.NextStr, 'lexer: path is one token');
    CheckEquals('heightmap(x.tga,4)', ReadImageProgram(L), 'lexer: image program');
    CheckNear(-5, L.ReadFloat, 'lexer: "- 5" read as a number');
    Check(L.Check('}'), 'lexer: Check');
    Check(L.AtEnd, 'lexer: at end');
  finally
    L.Free;
  end;
end;

{ The port's own Ogg Vorbis decoder (Doom3Vorbis) on the test level's
  hand made file (a tone: one spectral line of 7 / 64 in blocks of 256
  samples; libvorbis decodes it to the same samples), and how sounds
  reach it: D3SoundFile names an .ogg "<name>.ogg.wav", which the file
  system serves as a WAV file. }
procedure TestVorbis;
const
  { the first samples, as libvorbis decodes them too }
  First: array [0..7] of Integer = (2839, 3302, 3548, 3561, 3342, 2907, 2284, 1516);
var
  S: TStream;
  Mem: TMemoryStream;
  Bytes: array of Byte;
  Pcm: TVorbisPcm;
  Channels, Rate, I, Peak, Crossings, Got, Total: Integer;
  Raised, Same: Boolean;
  Vorbis: TVorbisStream;
  Part: array of SmallInt;
  SoundFile: TSoundFile;
  Streamed: TStreamedSoundFile;

  function WordAt(const Offset: Integer): Integer;
  begin
    Result := Bytes[Offset] or (Bytes[Offset + 1] shl 8);
  end;

  function SampleAt(const Index: Integer): Integer;
  begin
    Result := SmallInt(WordAt(44 + Index * 2));
  end;

begin
  Check(D3Fs.FileExists('sound/test/tone.ogg'), 'the test level has an Ogg Vorbis file');
  CheckEquals('sound/test/tone.ogg.d3ogg', D3SoundFile('sound/test/tone.wav'),
    'a sound''s .ogg is named for the port''s decoder');
  Check(D3Fs.FileExists('sound/test/tone.ogg.d3ogg'), 'which exists for the file system');
  Check(D3Fs.FileExists('sound/test/tone.ogg.wav'), 'and as the WAV file it decodes to');
  Check(not D3Fs.FileExists('sound/test/hum.ogg.wav') and not D3Fs.FileExists('sound/test/hum.ogg.d3ogg'),
    'not without the .ogg');
  CheckEquals(D3Fs.FileSize('sound/test/tone.ogg'), D3Fs.FileSize('sound/test/tone.ogg.d3ogg'),
    'its size is the .ogg''s');
  Check(D3Fs.FileSize('sound/test/tone.ogg') > 1000, 'the .ogg''s size is known');
  Check(not D3SoundStreamed('sound/test/tone.ogg.d3ogg'), 'a short sound is loaded whole');
  Check(D3StreamedSoundSize >= 100 * 1024, 'long ones (music, long loops) are streamed');
  CheckEquals('sound/test/hum.wav', D3SoundFile('sound/test/hum.wav'), 'a .wav without an .ogg stays');
  NativeVorbis := False;
  CheckEquals('sound/test/tone.ogg', D3SoundFile('sound/test/tone.wav'), 'CD3_NATIVE_VORBIS=0: the .ogg itself');
  NativeVorbis := True;

  S := D3Fs.OpenFile('sound/test/tone.ogg.wav');
  try
    Check(S <> nil, 'the .ogg opens as a WAV file');
    if S <> nil then
    begin
      CheckEquals(44 + 1152 * 2, S.Size, '9 half blocks of 128 samples, 16 bit (the first block gives none)');
      SetLength(Bytes, S.Size);
      S.ReadBuffer(Bytes[0], S.Size);
      Check((Bytes[0] = Ord('R')) and (Bytes[8] = Ord('W')) and (Bytes[36] = Ord('d')), 'a RIFF WAVE file');
      CheckEquals(1, WordAt(22), 'mono');
      CheckEquals(22050, WordAt(24) or (WordAt(26) shl 16), 'the rate');
      CheckEquals(16, WordAt(34), '16 bit');
      Peak := 0;
      Crossings := 0;
      for I := 0 to 1151 do
      begin
        Peak := Max(Peak, Abs(SampleAt(I)));
        if (I > 0) and ((SampleAt(I) < 0) <> (SampleAt(I - 1) < 0)) then
          Inc(Crossings);
      end;
      CheckNear(7 / 64 * 32767, Peak, 'the tone''s amplitude: 7 / 64', 2);
      { (line + 0.5) / 128 half cycles a sample: 10.5 / 128 * 1152 = 94.5 }
      Check(Abs(Crossings - 92) <= 6, Format('the tone''s frequency (%d zero crossings)', [Crossings]));
      for I := 0 to High(First) do
        CheckNear(First[I], SampleAt(I), Format('sample %d like libvorbis', [I]), 1);
    end;
  finally
    S.Free;
  end;

  { the decoder itself; damaged data raises or ends early, never crashes }
  S := D3Fs.OpenFile('sound/test/tone.ogg');
  Mem := TMemoryStream.Create;
  try
    Mem.CopyFrom(S, S.Size);
    DecodeOggVorbis(Mem.Memory, Mem.Size, Channels, Rate, Pcm);
    CheckEquals(1, Channels, 'decoded channels');
    CheckEquals(22050, Rate, 'decoded rate');
    CheckEquals(1152, Length(Pcm), 'decoded samples');
    { cut inside the audio: the samples of the whole pages before }
    DecodeOggVorbis(Mem.Memory, Mem.Size - 200, Channels, Rate, Pcm);
    Check((Length(Pcm) > 0) and (Length(Pcm) < 1152), 'a file cut off gives the samples before the cut');
    Raised := False;
    try
      DecodeOggVorbis(Mem.Memory, 40, Channels, Rate, Pcm);
    except
      on EDoom3Vorbis do
        Raised := True;
    end;
    Check(Raised, 'a file without its headers raises');
    Raised := False;
    PByte(Mem.Memory)[29] := Ord('x');
    try
      DecodeOggVorbis(Mem.Memory, Mem.Size, Channels, Rate, Pcm);
    except
      on EDoom3Vorbis do
        Raised := True;
    end;
    Check(Raised, 'not a Vorbis stream raises');
  finally
    Mem.Free;
    S.Free;
  end;

  { streaming: the samples a few at a time are the whole file's, a rewind
    starts again (a loop), and the stream keeps only a few blocks }
  S := D3Fs.OpenFile('sound/test/tone.ogg');
  Mem := TMemoryStream.Create;
  Vorbis := nil;
  try
    Mem.CopyFrom(S, S.Size);
    DecodeOggVorbis(Mem.Memory, Mem.Size, Channels, Rate, Pcm);
    Vorbis := TVorbisStream.Create(Mem.Memory, Mem.Size);
    CheckEquals(1152, Vorbis.TotalSamples, 'the stream knows its length');
    SetLength(Part, 100);
    Total := 0;
    Same := True;
    repeat
      Got := Vorbis.Read(@Part[0], 100);
      for I := 0 to Got - 1 do
        if (Total + I > High(Pcm)) or (Part[I] <> Pcm[Total + I]) then
          Same := False;
      Inc(Total, Got);
    until Got = 0;
    CheckEquals(1152, Total, 'read 100 samples at a time: all of them');
    Check(Same, 'the same samples as decoded at once');
    CheckEquals(0, Vorbis.Read(@Part[0], 100), 'nothing after the end');
    Vorbis.Rewind;
    CheckEquals(100, Vorbis.Read(@Part[0], 100), 'after a rewind it reads again');
    Same := True;
    for I := 0 to 99 do
      if Part[I] <> Pcm[I] then
        Same := False;
    Check(Same, 'from the start');
  finally
    Vorbis.Free;
    Mem.Free;
    S.Free;
  end;

  { the engine's sound loading reads it: whole (TSoundFile) and as a
    stream (TStreamedSoundFile, what a streamed sound's source reads from
    its thread) }
  SoundFile := TSoundFile.Create(D3FsUrl('sound/test/tone.ogg.d3ogg'));
  try
    CheckEquals(1, SoundFile.Channels, 'the engine loads the .ogg: channels');
    CheckEquals(1152 * 2, SoundFile.DataSize, 'its samples');
    CheckNear(1152 / 22050, SoundFile.Duration, 'its duration', 0.001);
    Check(SmallInt(PWord(SoundFile.Data)^) = 2839, 'its first sample');
  finally
    SoundFile.Free;
  end;
  Streamed := TStreamedSoundFile.Create(D3FsUrl('sound/test/tone.ogg.d3ogg'));
  try
    SetLength(Part, 2000);
    { an odd number of bytes: a sample is split over two reads }
    CheckEquals(333, Streamed.Read(Part[0], 333), 'a streamed read of 333 bytes');
    CheckEquals(1152 * 2 - 333, Streamed.Read(PByte(@Part[0])[333], 4000), 'the rest');
    Same := True;
    for I := 0 to 1151 do
      if Part[I] <> Pcm[I] then
        Same := False;
    Check(Same, 'the streamed samples are the decoded ones');
    CheckEquals(0, Streamed.Read(Part[0], 100), 'the end');
    Streamed.Rewind;
    CheckEquals(200, Streamed.Read(Part[0], 200), 'rewound for a loop');
    Check(Part[0] = Pcm[0], 'from the first sample');
  finally
    Streamed.Free;
  end;
end;

{ The PK4 reader's own deflate decoder against FPC's compressor: stored,
  fixed and dynamic blocks, long matches, and damaged data. }
procedure TestInflate;

  function RoundTrip(const Data: TBytes; const Level: TCompressionLevel): Boolean;
  var
    Deflated: TMemoryStream;
    C: TCompressionStream;
    Back: TBytes;
  begin
    Deflated := TMemoryStream.Create;
    try
      { True: raw deflate, like a ZIP entry }
      C := TCompressionStream.Create(Level, Deflated, True);
      try
        C.WriteBuffer(Data[0], Length(Data));
      finally
        C.Free;
      end;
      SetLength(Back, Length(Data));
      InflateRawData(Deflated.Memory, Deflated.Size, @Back[0], Length(Back));
      Result := CompareMem(@Data[0], @Back[0], Length(Data));
    finally
      Deflated.Free;
    end;
  end;

  function Fails(const Src: array of Byte; const DestSize: Integer): Boolean;
  var
    Back: TBytes;
  begin
    SetLength(Back, DestSize + 1);
    try
      InflateRawData(@Src[0], Length(Src), @Back[0], DestSize);
      Result := False;
    except
      on EDoom3Inflate do
        Result := True;
    end;
  end;

const
  { "a" in a fixed codes block }
  FixedA: array [0..2] of Byte = ($4B, $04, $00);
  { "abc" in a stored block }
  StoredAbc: array [0..7] of Byte = ($01, $03, $00, $FC, $FF, $61, $62, $63);
var
  Text, Noise, Runs, Mixed: TBytes;
  I, Seed: Integer;
  Level: TCompressionLevel;
  One: array [0..3] of Byte;
begin
  { text like the decls (dynamic codes, short matches) }
  SetLength(Text, 200000);
  for I := 0 to High(Text) do
    Text[I] := Ord('a') + (I * 7 + (I div 13) * (I mod 5)) mod 23;
  { noise (stored blocks, or codes of nearly 8 bits) }
  SetLength(Noise, 70000);
  Seed := 12345;
  for I := 0 to High(Noise) do
  begin
    Seed := (Seed * 1103515245 + 12345) and $7FFFFFFF;
    Noise[I] := (Seed shr 16) and 255;
  end;
  { long runs (matches of 258 at distance 1) and far matches }
  SetLength(Runs, 150000);
  for I := 0 to High(Runs) do
    if I < 40000 then
      Runs[I] := 7
    else
      Runs[I] := Noise[I mod 30000];
  SetLength(Mixed, 3);
  Mixed[0] := 1; Mixed[1] := 2; Mixed[2] := 3;

  for Level := Low(TCompressionLevel) to High(TCompressionLevel) do
  begin
    Check(RoundTrip(Text, Level), Format('inflate text (level %d)', [Ord(Level)]));
    Check(RoundTrip(Noise, Level), Format('inflate noise (level %d)', [Ord(Level)]));
    Check(RoundTrip(Runs, Level), Format('inflate runs and far matches (level %d)', [Ord(Level)]));
    Check(RoundTrip(Mixed, Level), Format('inflate 3 bytes (level %d)', [Ord(Level)]));
  end;

  FillChar(One, SizeOf(One), 0);
  InflateRawData(@FixedA[0], Length(FixedA), @One[0], 1);
  CheckEquals(Ord('a'), One[0], 'a fixed codes block');
  InflateRawData(@StoredAbc[0], Length(StoredAbc), @One[0], 3);
  Check((One[0] = Ord('a')) and (One[1] = Ord('b')) and (One[2] = Ord('c')) and (One[3] = 0), 'a stored block');

  Check(Fails(FixedA, 2), 'data shorter than the entry''s size raises');
  Check(Fails(StoredAbc, 2), 'data longer than the entry''s size raises');
  Check(Fails([$4B], 1), 'cut off data raises');
  Check(Fails([$01, $03, $00, $FC, $FE, $61, $62, $63], 3), 'a stored block''s bad length check raises');
  Check(Fails([$07, $00], 1), 'a bad block type raises');
  { a match before the start of the output: fixed codes, length 3, distance 1 }
  Check(Fails([$03, $02, $00], 3), 'a distance before the output''s start raises');
end;

procedure TestFiles;
var
  S: TStream;
  Maps: TStringList;
begin
  CheckEquals(128, D3Fs.FileCount, 'PK4 file count');
  Check(D3Fs.FileExists('maps/testmap.proc'), 'maps/testmap.proc exists');
  Check(D3Fs.FileExists('MAPS\TestMap.PROC'), 'lookups are case-insensitive, accept backslashes');
  Check(not D3Fs.FileExists('maps/mars_city1.proc'), 'no Doom 3 data in the test PK4');
  S := D3Fs.OpenFile('textures/test/floor_d.tga');
  try
    Check(S <> nil, 'open a deflated file');
    if S <> nil then
      CheckEquals(18 + 128 * 128 * 3, S.Size, 'inflated TGA size');
  finally
    S.Free;
  end;
  Maps := D3Fs.FindFiles('maps/', '.proc');
  try
    CheckEquals(1, Maps.Count, 'FindFiles maps/*.proc');
  finally
    Maps.Free;
  end;
end;

procedure TestDecls;
var
  M: TD3Material;
  Def: TStringList;
  Model: TD3ModelDecl;
  Snd: TD3SoundShader;
begin
  CheckEquals(68, Decls.DeclCount(dtMaterial), 'material count');
  CheckEquals(88, Decls.DeclCount(dtEntityDef), 'entityDef count');
  CheckEquals(8, Decls.DeclCount(dtModel), 'model decl count');
  CheckEquals(6, Decls.DeclCount(dtSkin), 'skin count');
  Check(Decls.Skin('skins/test/player_berserk') <> nil, 'the player''s berserk skin');
  CheckEquals('models/test/player_berserk', Decls.Skin('skins/test/player_berserk').Remap('models/test/player'),
    'the berserk skin remaps the body');
  { Doom 3's decl names lose their extension: a model decl's
    "skin skins/x.skin" names the skin skins/x }
  Check(Decls.Skin('skins/test/player_berserk.skin') = Decls.Skin('skins/test/player_berserk'),
    'a skin name with its file''s extension');
  CheckEquals(16, Decls.DeclCount(dtSound), 'sound shader count');
  { decls in a subfolder of sound/ aren't read, like Doom 3's
    (sound/temp/test_old.sndshd redefines test_pain and sorts first) }
  Check(Decls.SoundShader('test_old_only') = nil, 'a sound shader in a subfolder is not read');
  CheckEquals('sound/test/pain.wav', Decls.SoundShader('test_pain').Files[0], 'test_pain from sound/test.sndshd');
  CheckEquals(3, Decls.DeclCount(dtTable), 'table count');

  M := Decls.Material('textures/test/floor');
  Check(M.Defined, 'floor is declared');
  CheckEquals('textures/test/floor_d.tga', M.DiffuseImage, 'floor diffusemap');
  CheckEquals('heightmap(textures/test/floor_bmp.tga,6)', M.BumpImage, 'floor bumpmap program');
  CheckEquals('textures/test/floor_s.tga', M.SpecularImage, 'floor specularmap');

  M := Decls.Material('TEXTURES/TEST/WALL');
  CheckEquals('addnormals(textures/test/wall_local.tga,heightmap(textures/test/wall_bmp.tga,2))',
    M.BumpImage, 'wall addnormals program (case-insensitive name)');

  M := Decls.Material('textures/test/metal');
  CheckEquals('textures/test/metal_d.tga', M.DiffuseImage, 'metal diffuse from a "blend diffusemap" stage');
  CheckEquals('textures/test/metal_local.tga', M.BumpImage, 'metal bump from a stage');

  M := Decls.Material('textures/test/lightpanel');
  Check(M.DiffuseImage = '', 'lightpanel has no diffusemap');
  CheckEquals('textures/test/lightpanel.tga', M.StageImage, 'lightpanel stage map');
  Check(M.StageBlend = bmAdd, 'lightpanel blends additively');
  Check(not M.IsInvisible, 'lightpanel is drawn');

  Check(Decls.Material('lights/test_ambient').IsAmbientLight, 'ambientLight keyword');
  M := Decls.Material('textures/does/not_exist');
  Check(not M.Defined, 'undeclared material is implicit');
  CheckEquals('textures/does/not_exist', M.DiffuseImage, 'implicit material uses its name as image');
  M := Decls.Material('textures/common/entitygui2');
  CheckEquals('entity2', M.GuiSurf, 'undefined entitygui2 is the entity''s gui2 screen');
  CheckEquals('', M.DiffuseImage, 'undefined entitygui2 has no image');

  Def := Decls.EntityDef('monster_test_blob');
  Check(Def <> nil, 'entityDef monster_test_blob');
  if Def <> nil then
  begin
    CheckEquals('test_blob', Def.Values['model'], 'entityDef model');
    CheckEquals('80', Def.Values['health'], 'entityDef overrides inherited health');
    CheckEquals('idAI', Def.Values['spawnclass'], 'entityDef inherits spawnclass');
  end;

  Model := Decls.ModelDecl('test_blob');
  Check(Model <> nil, 'model decl test_blob');
  if Model <> nil then
  begin
    CheckEquals('models/md5/test/blob.md5mesh', Model.Mesh, 'model mesh');
    CheckEquals('models/md5/test/blob_walk.md5anim', Model.AnimFile('walk'), 'model anim (with frame commands)');
    CheckEquals(8, Model.Anims.Count, 'model anim count');
  end;

  Snd := Decls.SoundShader('test_hum');
  Check(Snd <> nil, 'sound shader test_hum');
  if Snd <> nil then
  begin
    Check(Snd.Looping, 'test_hum loops');
    CheckNear(15, Snd.MaxDistance, 'test_hum maxDistance');
    CheckNear(-6, Snd.Volume, 'test_hum volume');
    CheckEquals('sound/test/hum.wav', Snd.Files[0], 'test_hum file');
  end;
end;

{ listDef (idListWindow): rows from "<name>_item_<i>", a click selects one
  ("<name>_sel_0") and runs onAction (the PDA's lists) }
procedure TestGuiLists;
var
  Gui: TD3Gui;
  L: TD3GuiWindow;
  Img: TRGBAlphaImage;
  H: Single;
begin
  Gui := TD3Gui.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 ' +
      'listDef mails { rect 100, 100, 400, 200 textscale 0.25 forecolor 1, 1, 1, 1 tabstops "0, 150, 300" ' +
      'onAction { set "cmd" "updatepda" ; } } }'), 'GUI with a listDef');
    L := Gui.FindWindow('mails');
    Check((L <> nil) and L.IsList, 'listDef parsed as a list');
    if L = nil then
      Exit;
    CheckEquals(3, Length(L.Tabstops), 'tab stops');
    Gui.SetState('mails_item_0', 'Alice' + #9 + 'Hello' + #9 + 'today');
    Gui.SetState('mails_item_1', 'Bob' + #9 + 'Re: Hello' + #9 + 'now');
    CheckEquals(2, Gui.ListCount(L), 'two rows (up to the first empty item)');
    CheckEquals(-1, Gui.ListSelection(L), 'nothing selected');
    H := Gui.ListRowHeight(L);
    Check(H > 4, 'a row height');
    Gui.Activate(0);
    { the second row }
    Gui.SetCursor(200, 100 + H * 1.5);
    Check(Gui.Click, 'a click on the list runs its onAction');
    CheckEquals(1, Gui.ListSelection(L), 'the row clicked is selected');
    CheckEquals('updatepda', Gui.TakeCmd, 'the onAction command');
    Img := RenderGui(Gui, nil);
    try
      Check(Img <> nil, 'the list draws');
    finally
      Img.Free;
    end;
  finally
    Gui.Free;
  end;
end;

{ guis/pda.gui's constructs: parenthesized expressions, comments after
  values; the windows after them keep their parents }
procedure TestGuiNesting;
var
  Gui: TD3Gui;
begin
  Gui := TD3Gui.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop {' + LineEnding +
      ' rect 0,0,640,480' + LineEnding +
      ' windowDef ItemIconBG {' + LineEnding +
      '  visible 1' + LineEnding +
      '  rect 570,480,59,40' + LineEnding +
      '  windowDef NoItem {' + LineEnding +
      '   visible ("gui::inv_count" == 0)' + LineEnding +
      '   rect 13,4,32,32' + LineEnding +
      '  }' + LineEnding +
      '  windowDef ItemIcon {' + LineEnding +
      '   visible ("gui::inv_count" > 0)' + LineEnding +
      '   onMouseEnter {' + LineEnding +
      '    transition "TextItemName::forecolor" "1 1 1 0.8" "1 1 1 0.4" "150" ;' + LineEnding +
      '   }' + LineEnding +
      '  }' + LineEnding +
      ' }' + #9 + LineEnding +
      ' windowDef TextItemName {' + LineEnding +
      '  rect 400,400,232,18 //565,415,67,18' + LineEnding +
      '  //rect 327,415,232,18' + LineEnding +
      '  text "gui::inv_name_0"' + LineEnding +
      ' }' + LineEnding +
      ' windowDef Last { rect 0,0,10,10 }' + LineEnding +
      '}'), 'the pda.gui snippet loads');
    Check(Gui.FindWindow('TextItemName') <> nil, 'TextItemName parsed');
    if Gui.FindWindow('TextItemName') <> nil then
      CheckEquals('Desktop', Gui.FindWindow('TextItemName').Parent.Name, 'TextItemName is the desktop''s child');
    Check(Gui.FindWindow('Last') <> nil, 'the window after it parsed');
    Gui.SetState('inv_count', '0');
    Check(Gui.PropVisible(Gui.FindWindow('NoItem')), 'visible ("gui::inv_count" == 0)');
    Check(not Gui.PropVisible(Gui.FindWindow('ItemIcon')), 'visible ("gui::inv_count" > 0)');
  finally
    Gui.Free;
  end;
end;

{ idWindow clips the text and children to the window's rect (unless
  noclip): the PDA hides its objectives by shrinking them to height 0. A
  click passes on to the next window under the cursor when the first
  handles nothing (the PDA's tabs under a decoration). }
procedure TestGuiClipping;
var
  Gui: TD3Gui;
  Img: TRGBAlphaImage;

  function Red(const GX, GY: Single): Integer;
  begin
    Result := PVector4Byte(Img.PixelPtr(Round(GX * Img.Width / 640),
      Img.Height - 1 - Round(GY * Img.Height / 480)))^.X;
  end;

begin
  Gui := TD3Gui.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 backcolor 0, 0, 0, 1 ' +
      'windowDef Shut { rect 100, 100, 200, 0 windowDef Inner { rect 0, 0, 100, 100 backcolor 1, 0, 0, 1 } } ' +
      'windowDef Open { rect 400, 100, 50, 50 windowDef Big { rect 0, 0, 100, 100 backcolor 1, 0, 0, 1 } } ' +
      'windowDef Free { rect 100, 300, 50, 0 noclip 1 windowDef Out { rect 0, 0, 100, 100 backcolor 1, 0, 0, 1 } } ' +
      'windowDef Tab { rect 500, 300, 100, 50 onAction { set "cmd" "tab" ; } } ' +
      'windowDef Deco { rect 500, 300, 100, 50 } }'), 'GUI for clipping');
    Img := RenderGui(Gui, nil);
    try
      CheckEquals(0, Red(150, 150), 'a child of a window of height 0 is hidden');
      CheckEquals(255, Red(420, 120), 'a child inside its parent draws');
      CheckEquals(0, Red(470, 170), 'a child is clipped to its parent''s rect');
      CheckEquals(255, Red(120, 320), 'noclip lets a child draw outside');
    finally
      Img.Free;
    end;
    Gui.Activate(0);
    Gui.SetCursor(550, 320);
    Check(Gui.Click, 'a click passes through a window that handles nothing');
    CheckEquals('tab', Gui.TakeCmd, 'the window below runs its onAction');
  finally
    Gui.Free;
  end;
end;

{ Synced anims (an anim listing several md5anim files: the retail player's
  aim down / straight / up), weighted like idAnimBlend::SetSyncedAnimWeight,
  and an md5 model's shader parameters. }
procedure TestSyncedAnims;
var
  Decl: TD3ModelDecl;
  Md5: TD3Md5Model;
  Synced, Plain: TD3Md5Instance;
  A, B: TVector3;
begin
  Decl := Decls.ModelDecl('model_test_player');
  Check(Decl <> nil, 'model_test_player');
  if Decl = nil then
    Exit;
  CheckEquals('models/md5/test/blob_idle.md5anim', Decl.Anims.Values['aimtest'], 'the first file is the anim');
  CheckEquals('models/md5/test/player_crouch.md5anim', Decl.Anims.Values['aimtest#1'], 'the second file');
  CheckEquals('models/md5/test/player_death.md5anim', Decl.Anims.Values['aimtest#2'], 'the third file');
  Md5 := Md5Cache.Model(Decl.Mesh);
  Synced := TD3Md5Instance.Create(Md5, Decl.Anims);
  Plain := TD3Md5Instance.Create(Md5, Decl.Anims);
  try
    Check(Synced.PlayAnim('aimtest') and Plain.PlayAnim('idle'), 'aimtest and idle');
    Synced.Update(0.1);
    Plain.Update(0.1);
    Check(Synced.JointPosition('head', A) and Plain.JointPosition('head', B), 'head joints');
    CheckVectorNear(B, A, 'by default only the first file plays (Doom 3''s weights)', 0.01);
    Check(Plain.PlayAnim('crouch'), 'crouch');
    Plain.Update(0.1);
    Synced.SyncWeights := Vector3(0, 1, 0);
    Check(Synced.JointPosition('head', A) and Plain.JointPosition('head', B), 'head joints again');
    CheckVectorNear(B, A, 'weight on the second file: its pose', 0.01);
    Synced.SyncWeights := Vector3(0.5, 0.5, 0);
    Check(Synced.JointPosition('head', A), 'head joint blended');
    Check((PointsDistance(A, B) > 0.5) and (A.Y < 70), 'half and half: between idle and crouch');
    CheckNear(1, Synced.Parms.Parms[0], 'an md5 model''s parm0 defaults to 1', 0.001);
    CheckNear(0, Synced.Parms.Parms[4], 'its parm4 (the time offset) to 0', 0.001);
  finally
    FreeAndNil(Synced);
    FreeAndNil(Plain);
  end;
end;

{ idAnimator's torso channel: the model decl's "channel torso" joints play
  their own anim over the body's (the player body's weapon anims) }
procedure TestTorsoChannel;
var
  Decl: TD3ModelDecl;
  Both, Legs, Torso: TD3Md5Instance;
  Md5: TD3Md5Model;
  A, B: TVector3;
  MA, MB: TMatrix4;
begin
  Decl := Decls.ModelDecl('model_test_player');
  Check(Decl <> nil, 'model_test_player');
  if Decl = nil then
    Exit;
  CheckEquals('*arm_l *arm_r *head', Decl.Channels.Values['torso'], 'the torso channel''s joints');
  CheckEquals('*origin -*arm_l -*arm_r -*head', Decl.Channels.Values['legs'], 'the legs channel''s joints');
  Md5 := Md5Cache.Model(Decl.Mesh);
  Both := TD3Md5Instance.Create(Md5, Decl.Anims);
  Legs := TD3Md5Instance.Create(Md5, Decl.Anims);
  Torso := TD3Md5Instance.Create(Md5, Decl.Anims);
  try
    Both.SetTorsoChannel(Decl.Channels.Values['torso']);
    Check(Both.HasTorsoChannel, 'a torso channel');
    Check(not Legs.PlayTorsoAnim('test_pistol_fire1'), 'no torso anim without a channel');
    Check(Both.PlayAnim('idle') and Legs.PlayAnim('idle'), 'idle');
    Check(Both.PlayTorsoAnim('test_pistol_fire1', False), 'test_pistol_fire1 on the torso');
    CheckEquals('test_pistol_fire1', Both.TorsoAnim, 'the torso anim');
    Check(Torso.PlayAnim('test_pistol_fire1', False), 'test_pistol_fire1 alone');
    Both.Update(0.2);
    Legs.Update(0.2);
    Torso.Update(0.2);
    Check(Both.JointPosition('leg_l', A) and Legs.JointPosition('leg_l', B), 'leg_l');
    CheckVec3(B, A, 'the legs play the body''s anim');
    { the arm's own move from the torso's anim, relative to its parent (the
      body, on the legs' anim) }
    Check(Both.JointTransform('arm_r', MA) and Legs.JointTransform('arm_r', MB), 'arm_r');
    A := MA.MultDirection(Vector3(0, 0, -1));
    B := MB.MultDirection(Vector3(0, 0, -1));
    Check(PointsDistance(A, B) > 0.1, 'the arms play the torso''s anim (they turn)');
    Check(not Both.TorsoAnimFinished, 'the torso anim plays');
    Both.Update(5);
    Check(Both.TorsoAnimFinished, 'the torso anim finished');
    Check(Both.PlayTorsoAnim(''), 'the torso channel stops');
    CheckEquals('', Both.TorsoAnim, 'no torso anim');
  finally
    Both.Free;
    Legs.Free;
    Torso.Free;
  end;
end;

type
  TFrameCommandLog = class
    Lines: TStringList;
    procedure Command(const Sender: TD3Md5Instance; const ACommand: String);
  end;

procedure TFrameCommandLog.Command(const Sender: TD3Md5Instance; const ACommand: String);
begin
  Lines.Add(ACommand);
end;

{ idAnimator's channels each fire their anim's frame commands: a
  monster's melee on its torso while its legs walk; an anim started
  partway skips the commands before its start }
procedure TestTorsoFrameCommands;
var
  Decl: TD3ModelDecl;
  Inst: TD3Md5Instance;
  Log: TFrameCommandLog;
begin
  Decl := Decls.ModelDecl('test_blob');
  Check(Decl <> nil, 'test_blob');
  if Decl = nil then
    Exit;
  Inst := TD3Md5Instance.Create(Md5Cache.Model(Decl.Mesh), Decl.Anims);
  Log := TFrameCommandLog.Create;
  Log.Lines := TStringList.Create;
  try
    Inst.SetTorsoChannel(Decl.Channels.Values['torso']);
    Inst.FrameCommands := Decl.FrameCommands;
    Inst.OnFrameCommand := @Log.Command;
    Check(Inst.PlayAnim('walk'), 'walk');
    Check(Inst.PlayTorsoAnim('melee', False), 'melee on the torso');
    { 0.15 s: melee's frame 4 (0.125 s) is past, walk's frame 6 (0.208) not }
    Inst.Update(0.1);
    Inst.Update(0.05);
    CheckEquals(1, Log.Lines.Count, 'one command after 0.15 s');
    CheckEquals('melee damage_test_melee', Log.Lines.Text.Trim, 'the torso''s melee fired');
    Inst.Update(0.1);
    CheckEquals(2, Log.Lines.Count, 'two commands after 0.25 s');
    CheckEquals('sound_body snd_footstep', Log.Lines[1].Trim, 'the legs'' footstep fired');
    Log.Lines.Clear;
    Check(Inst.PlayTorsoAnim('melee', False, 0, 0.2), 'melee on the torso from 0.2 s');
    Check(Inst.PlayAnim('melee', False, 0, 0.2), 'melee on the body from 0.2 s');
    Inst.Update(0.1);
    CheckEquals(0, Log.Lines.Count, 'started past its frame 4: no melee');
    CheckNear(0.3, Inst.TorsoTime, 'the torso''s time from its start', 0.0001);
    CheckNear(0.3, Inst.AnimTime, 'the body''s time from its start', 0.0001);
    { stopped with a blend, the torso's joints go back to the body's }
    Check(Inst.PlayTorsoAnim('', False, 0.25), 'the torso channel stops');
    CheckEquals('', Inst.TorsoAnim, 'no torso anim');
  finally
    Log.Lines.Free;
    Log.Free;
    Inst.Free;
  end;
end;

{ idAnimBlend's cross-fade: an anim played with blend frames starts from
  the pose before it and reaches its own when the blend is over }
procedure TestAnimBlend;
var
  Decl: TD3ModelDecl;
  Md5: TD3Md5Model;
  Blended, Plain: TD3Md5Instance;
  IdleHead, A, B: TVector3;
begin
  Decl := Decls.ModelDecl('model_test_player');
  Check(Decl <> nil, 'model_test_player');
  if Decl = nil then
    Exit;
  Md5 := Md5Cache.Model(Decl.Mesh);
  Blended := TD3Md5Instance.Create(Md5, Decl.Anims);
  Plain := TD3Md5Instance.Create(Md5, Decl.Anims);
  try
    Check(Blended.PlayAnim('idle') and Plain.PlayAnim('idle'), 'idle');
    Blended.Update(0.1);
    Plain.Update(0.1);
    Check(Blended.JointPosition('head', IdleHead), 'the idle head');
    Check(Plain.JointPosition('head', A), 'the plain idle head');
    Check(Blended.PlayAnim('crouch', True, 0.5) and Plain.PlayAnim('crouch', True), 'crouch');
    CheckNear(0.5, Blended.BlendLeft, 'a blend of 0.5 s', 0.001);
    CheckNear(0, Plain.BlendLeft, 'no blend without blend frames', 0.001);
    Blended.Update(0.1);
    Plain.Update(0.1);
    Check(Blended.JointPosition('head', A) and Plain.JointPosition('head', B), 'heads after 0.1 s');
    Check(PointsDistance(B, IdleHead) > 1, 'the crouch moves the head');
    Check(PointsDistance(A, IdleHead) < PointsDistance(B, IdleHead) * 0.5,
      'blending: the head still near its idle place (the old pose weighs 0.8)');
    Blended.Update(0.5);
    Plain.Update(0.5);
    CheckNear(0, Blended.BlendLeft, 'the blend is over', 0.001);
    Check(Blended.JointPosition('head', A) and Plain.JointPosition('head', B), 'heads after the blend');
    CheckVectorNear(B, A, 'after the blend: the crouch''s own pose', 0.01);
  finally
    FreeAndNil(Blended);
    FreeAndNil(Plain);
  end;
end;

{ idWindow::Trigger: onTrigger scripts with a window variable (the Mars City
  bio scanners: the first trigger opens the screen, the second scans) }
procedure TestGuiTrigger;
var
  Gui: TD3Gui;
begin
  Gui := TD3Gui.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 float "trigone" 0 ' +
      'onTrigger { if ("trigone" == 1) { set "Second::text" "two" ; } else { set "trigone" "1" ; ' +
      'set "First::text" "one" ; } } ' +
      'windowDef First { rect 0, 0, 10, 10 text "" } windowDef Second { rect 0, 10, 10, 10 text "" } }'),
      'a GUI with onTrigger');
    Gui.Activate(0);
    Check(Gui.Trigger, 'onTrigger ran');
    CheckEquals('one', Gui.PropText(Gui.FindWindow('First')), 'the first trigger: the else branch');
    CheckEquals('', Gui.PropText(Gui.FindWindow('Second')), 'not the second yet');
    Gui.Trigger;
    CheckEquals('two', Gui.PropText(Gui.FindWindow('Second')), 'the second trigger sees "trigone" == 1');
  finally
    Gui.Free;
  end;
end;

{ choiceDef, sliderDef, editDef (idChoiceWindow, idSliderWindow,
  idEditWindow) with their cvars; keys, focus, onEsc }
procedure TestGuiWidgets;
var
  Gui: TD3Gui;
begin
  GuiCvars.Clear;
  GuiCvars.Values['ui_skill'] := '1';
  Gui := TD3Gui.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 onEsc { set "cmd" "close" ; } ' +
      'choiceDef Skill { rect 0, 0, 200, 40 choices "Easy;Medium;Hard" cvar "ui_skill" } ' +
      'choiceDef Mode { rect 0, 50, 200, 40 choices "On;Off" values "1;0" choiceType 1 cvar "ui_mode" } ' +
      'sliderDef Vol { rect 0, 100, 200, 20 low 0 high 10 step 1 cvar "s_volume" } ' +
      'editDef Name { rect 0, 200, 200, 30 maxchars 4 cvar "ui_name" onEnter { set "cmd" "entered" ; } } }'),
      'a GUI with widgets');
    Gui.Activate(0);
    CheckEquals('Medium', Gui.PropText(Gui.FindWindow('Skill')), 'the choice from its cvar');
    Gui.SetCursor(100, 20);
    Check(Gui.Click, 'a click on the choice');
    CheckEquals('Hard', Gui.PropText(Gui.FindWindow('Skill')), 'the next choice');
    CheckEquals('2', GuiCvar('ui_skill'), 'choiceType 0: the cvar gets the index');
    Gui.Click;
    CheckEquals('Easy', Gui.PropText(Gui.FindWindow('Skill')), 'around to the first');
    Gui.SetCursor(100, 70);
    Gui.Click;
    CheckEquals('0', GuiCvar('ui_mode'), 'choiceType 1: the cvar gets the value');
    { the slider: a click at 30 percent, then dragged to the end }
    Gui.SetCursor(60, 110);
    Gui.Click;
    CheckEquals('3', GuiCvar('s_volume'), 'the slider''s value under the cursor (in steps)');
    Gui.SetCursor(250, 110);
    CheckEquals('10', GuiCvar('s_volume'), 'dragged to the end');
    Gui.ClickRelease;
    Gui.SetCursor(60, 110);
    CheckEquals('10', GuiCvar('s_volume'), 'released: no more dragging');
    { the edit: focus, typing (up to maxchars), backspace, enter }
    Gui.SetCursor(50, 210);
    Gui.Click;
    Check(Gui.Focus = Gui.FindWindow('Name'), 'a click focuses the edit');
    Gui.KeyDown(0, 'a');
    Gui.KeyDown(0, 'b');
    Gui.KeyDown(0, 'c');
    Gui.KeyDown(8, #0);
    Gui.KeyDown(0, 'd');
    Gui.KeyDown(0, 'e');
    Gui.KeyDown(0, 'f');
    CheckEquals('abde', GuiCvar('ui_name'), 'typed, backspaced, up to maxchars 4');
    CheckEquals('abde_', Gui.PropText(Gui.FindWindow('Name')), 'the edit shows its cursor while focused');
    Gui.KeyDown(13, #0);
    CheckEquals('entered', Gui.TakeCmd, 'enter runs onEnter');
    Check(Gui.Focus = nil, 'enter ends the focus');
    Check(Gui.KeyDown(27, #0), 'escape');
    CheckEquals('close', Gui.TakeCmd, 'escape runs the desktop''s onEsc');
  finally
    Gui.Free;
    GuiCvars.Clear;
  end;
end;

{ The title menu GUI (guis/mainmenu.gui): a stray "*/" is skipped like
  Doom 3 does, #include brings another file's windows in, NoIntro and the
  buttons' commands; property values with table lookups and operators }
procedure TestMenuGui;
var
  Gui: TD3Gui;
begin
  Gui := TD3Gui.Create;
  try
    { the retail main menu's lone "*/" ate the next "windowDef" (the rest
      of the file was lost) }
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 */ windowDef A { rect 1, 2, 3, 4 } ' +
      'windowDef B { rect 5, 6, 7, 8 } }'), 'a stray token');
    CheckEquals(3, Gui.WindowCount, 'a stray "*/" is skipped');
    Check(Gui.LoadFromText('windowDef Desktop { #include "guis/none.pd" windowDef A { rect 1, 2, 3, 4 } }'),
      'a missing include');
    CheckEquals(2, Gui.WindowCount, 'a missing #include is skipped');

    Check(Gui.LoadFromVfs('guis/mainmenu.gui'), 'the test title menu loads');
    CheckEquals(6, Gui.WindowCount, 'the menu''s windows with the included bar');
    Check(Gui.FindWindow('menubar') <> nil, '#include "guis/test_menu_bar.pd"');
    Check(Gui.FindWindow('quit') <> nil, 'the windows after the stray "*/"');
    Gui.Activate(0);
    Gui.NamedEvent('NoIntro');
    CheckNear(0.8, Gui.PropVec4(Gui.FindWindow('title'), 'forecolor').Y, 'NoIntro ran');
    Gui.SetCursor(320, 240);
    Check(Gui.Click, 'NEW GAME clicked');
    CheckEquals('startgame testmap', Gui.TakeCmd, 'NEW GAME: startgame');
    Gui.SetCursor(320, 300);
    Gui.Click;
    CheckEquals('maplist', Gui.TakeCmd, 'MAP LIST');
    Check(Gui.KeyDown(27, #0), 'escape: onESC');
    CheckEquals('close', Gui.TakeCmd, 'escape: close');
  finally
    Gui.Free;
  end;
end;

{ rotate / shear (idWindow::SetupTransforms): a window turned around its
  center }
procedure TestGuiTransforms;
var
  Gui: TD3Gui;
  Img: TRGBAlphaImage;
  Quads: TGuiQuadList;

  function Red(const GX, GY: Single): Integer;
  begin
    Result := PVector4Byte(Img.PixelPtr(Round(GX * Img.Width / 640),
      Img.Height - 1 - Round(GY * Img.Height / 480)))^.X;
  end;

begin
  Gui := TD3Gui.Create;
  try
    { a bar 200 wide, 20 high around (320, 240); turned 90 degrees it is
      20 wide and 200 high }
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 backcolor 0, 0, 0, 1 ' +
      'windowDef Bar { rect 220, 230, 200, 20 backcolor 1, 0, 0, 1 rotate 90 } }'), 'a rotated window');
    Img := RenderGui(Gui, nil);
    try
      CheckEquals(255, Red(320, 240), 'the center stays');
      CheckEquals(255, Red(320, 320), 'turned: it reaches down');
      CheckEquals(0, Red(400, 240), 'turned: not along x any more');
    finally
      Img.Free;
    end;
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 backcolor 0, 0, 0, 1 ' +
      'windowDef Bar { rect 220, 230, 200, 20 backcolor 1, 0, 0, 1 shear 1, 0 } }'), 'a sheared window');
    Img := RenderGui(Gui, nil);
    try
      CheckEquals(255, Red(320, 240), 'sheared: the center stays');
      { Doom 3 transforms row vectors: shear.x moves y along x }
      CheckEquals(255, Red(400, 320), 'sheared 1, 0: its right end goes down 80');
      CheckEquals(0, Red(400, 240), 'not where it was');
    finally
      Img.Free;
    end;
    { the same recorded for the GPU (RecordGuiQuads): the bar's quad, its
      top-right corner (420, 230) sheared to (420, 330) }
    Quads := TGuiQuadList.Create;
    try
      RecordGuiQuads(Gui, 640, 480, Quads);
      CheckEquals(2, Quads.Count, 'recorded: the desktop and the bar');
      Check(Quads.Quads[1].Color.X = 1, 'recorded: the bar is red');
      Check((Abs(Quads.Quads[1].P[1].X - 420) < 0.01) and (Abs(Quads.Quads[1].P[1].Y - 330) < 0.01),
        Format('recorded: the sheared corner at 420 330 (%.2f %.2f)', [Quads.Quads[1].P[1].X, Quads.Quads[1].P[1].Y]));
      Check(Abs(Quads.Quads[1].P[3].Y - 150) < 0.01, 'recorded: the bottom-left corner goes up 80');
    finally
      Quads.Free;
    end;
  finally
    Gui.Free;
  end;
end;

{ Doom 3's HUD GUI (guis/hud.gui like): the player's state keys, the
  named events for changes, per-component expressions with tables, the
  transparent render }
procedure TestHudGui;
const
  HudText =
    'windowDef Desktop { rect 0, 0, 640, 480 backcolor 0, 0, 0, 0 ' +
    '  definevec4 "$flick" 1, 0, 0, sinTable[ 0.25 ] / 2 ' +
    '  onNamedEvent updateArmorHealthAir { ' +
    '    if ("gui::player_health" <= 35) { set "Health::forecolor" "1 0 0 1" ; } ' +
    '    else { set "Health::forecolor" "0 1 0 1" ; } } ' +
    '  windowDef Health { rect 10, 400, 40, 30 text "gui::player_health" textscale 0.38 textalign 1 ' +
    '    shear 0, -0.33 } ' +
    '  windowDef Bar { rect 100, 440, ("gui::player_health" * 2), 10 ' +
    '    backcolor 1, 1, 1, sinTable[ 0.25 ] * 0.5 } ' +
    '  windowDef Glow { rect 300, 100, 20, 20 backcolor "$flick" } ' +
    '}';
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Hud: TD3HudGui;
  A: TD3Actor;
  M: TD3Monster;
  RemoveMe: TRemoveType;
  Img: TRGBAlphaImage;
  Eye: TVector3;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  Hud := TD3HudGui.Create;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the HUD GUI');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    for A in Game.Actors do
      A.Thinking := False;
    for M in Game.Monsters do
      M.Dormant := True;
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.1, Eye);
    RemoveMe := rtNone;
    Map.Update(0.1, RemoveMe);

    Check(Hud.LoadFromText(HudText), 'the HUD GUI parses');
    CheckEquals(4, Hud.Gui.WindowCount, 'expressions with tables don''t end the desktop');
    Hud.Update(Game, 0, 'room a');
    CheckEquals('100', Hud.Gui.StateValue('player_health'), 'player_health');
    CheckEquals('room a', Hud.Gui.StateValue('location'), 'location');
    CheckEquals('1', Hud.Gui.StateValue('weapon0'), 'the fists: carried');
    CheckEquals('2', Hud.Gui.StateValue('weapon1'), 'the pistol: the ideal weapon');
    CheckEquals('0', Hud.Gui.StateValue('weapon2'), 'no shotgun');
    Check(Hud.Events.IndexOf('updateArmorHealthAir') >= 0, 'updateArmorHealthAir at the start');
    Check(Hud.Events.IndexOf('updateAmmo') >= 0, 'updateAmmo at the start');
    Check(Hud.Events.IndexOf('weaponChange') >= 0, 'weaponChange at the start');
    CheckNear(1, Hud.Gui.PropVec4(Hud.Gui.FindWindow('Health'), 'forecolor').Y, 'healthy: green');
    CheckNear(200, Hud.Gui.PropVec4(Hud.Gui.FindWindow('Bar'), 'rect').Z, 'a parenthesized rect part');
    CheckNear(0.5, Hud.Gui.PropVec4(Hud.Gui.FindWindow('Bar'), 'backcolor').W, 'a table lookup in a part');
    CheckNear(0.5, Hud.Gui.PropVec4(Hud.Gui.FindWindow('Glow'), 'backcolor').W, 'a variable''s expression');

    { changes send their events }
    Hud.Events.Clear;
    Hud.Update(Game, 100, 'room a');
    CheckEquals(0, Hud.Events.Count, 'nothing changed: no events');
    Game.Health := 30;
    Hud.Update(Game, 200, 'room a');
    Check(Hud.Events.IndexOf('updateArmorHealthAir') >= 0, 'health changed');
    CheckNear(0, Hud.Gui.PropVec4(Hud.Gui.FindWindow('Health'), 'forecolor').Y, 'low health: red');
    Game.Health := 60;
    Hud.Events.Clear;
    Hud.Update(Game, 300, 'room a');
    Check(Hud.Events.IndexOf('healthPulse') >= 0, 'healthPulse when health goes up');
    Hud.Events.Clear;
    Game.Give('weapon', 'weapon_test_shotgun');
    Hud.Update(Game, 400, 'room a');
    CheckEquals('2', Hud.Gui.StateValue('newweapon'), 'newweapon: the shotgun''s slot');
    Check(Hud.Events.IndexOf('newWeapon') >= 0, 'newWeapon');
    Hud.Pickup('Test Armor');
    CheckEquals('Test Armor', Hud.Gui.StateValue('itemtext1'), 'a pickup line');
    Check(Hud.Events.IndexOf('itemPickup1') >= 0, 'itemPickup1');

    { the envirosuit (Resurrection of Evil): its air time is the HUD's
      powerup bar of 60 s (idPlayer::UpdatePowerupHud) }
    Hud.Events.Clear;
    CheckEquals(-1, Game.HudPowerupPercent, 'no powerup to show at the start');
    Check(not Game.EnviroSuitOn, 'no envirosuit at the start');
    Check(Game.GivePowerUp(PowerupEnvirosuit, 1000), 'the envirosuit given');
    Check(Game.GivePowerUp(PowerupEnvirotime, 30), 'its air time given');
    Check(Game.EnviroSuitOn, 'the envirosuit is on');
    CheckEquals(50, Game.HudPowerupPercent, '30 s of air: half the bar');
    Hud.Update(Game, 500, 'room a');
    Check(Hud.Events.IndexOf('Powerup') >= 0, 'the HUD gets "Powerup"');
    CheckEquals('50', Hud.Gui.StateValue('player_powerup'), 'player_powerup');
    CheckEquals('30', Hud.Gui.StateValue('player_poweruptime'), 'player_poweruptime');
    Hud.Events.Clear;
    Hud.Update(Game, 600, 'room a');
    Check(Hud.Events.IndexOf('Powerup') < 0, '"Powerup" only once');
    Game.ClearPowerUp(PowerupEnvirotime);
    CheckEquals(-1, Game.HudPowerupPercent, 'cleared: nothing to show');
    Hud.Update(Game, 700, 'room a');
    Check(Hud.Events.IndexOf('noPowerup') >= 0, 'the HUD gets "noPowerup"');
    Check(Game.EnviroSuitOn, 'the suit stays on without air time');
    Game.ClearPowerUp(PowerupEnvirosuit);
    Check(not Game.EnviroSuitOn, 'the envirosuit is off');

    { transparent where nothing is drawn, opaque on the bar }
    Img := Hud.Render;
    try
      CheckEquals(0, PVector4Byte(Img.PixelPtr(Img.Width div 2, Img.Height div 2))^.W, 'clear background');
      Check(PVector4Byte(Img.PixelPtr(Round(150 * Img.Width / 640), Img.Height - 1 - Round(445 * Img.Height / 480)))^.W > 100,
        'the bar shows (half transparent)');
    finally
      Img.Free;
    end;
  finally
    Hud.Free;
    Game.Free;
    World.Free;
  end;
end;

{ remoteRenderMap: the stage's size and dynamic image; a GUI background
  mapping a dynamic image draws what the game rendered into it }
procedure TestRemoteViews;
var
  M: TD3Material;
  Gui: TD3Gui;
  Img, Cam: TRGBAlphaImage;
  Wanted: TStringArray;
begin
  M := Decls.Material('textures/test/remotecam');
  CheckEquals(128, M.RemoteWidth, 'remoteRenderMap width');
  CheckEquals(64, M.RemoteHeight, 'remoteRenderMap height');
  CheckEquals('textures/dynamic/testcam.tga', M.RemoteImage, 'remoteRenderMap image');
  Check(M.IsInvisible, 'an rgba 0 stage draws nothing itself');
  Gui := TD3Gui.Create;
  Cam := TRGBAlphaImage.Create(4, 4);
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 backcolor 0, 0, 0, 1 ' +
      'windowDef View { rect 0, 0, 640, 480 background "textures/test/remoteview" matcolor 1, 1, 1, 1 } }'),
      'a GUI showing a camera');
    TakeWantedDynamicImages;
    Img := RenderGui(Gui, nil);
    Img.Free;
    Wanted := TakeWantedDynamicImages;
    Check((Length(Wanted) = 1) and (Wanted[0] = 'textures/dynamic/testcam'), 'the GUI asks for the camera''s image');
    Check(Gui.HasVideo, 'it redraws while shown');
    Cam.Clear(Vector4Byte(0, 255, 0, 255));
    SetGuiDynamicImage('textures/dynamic/testcam', Cam);
    Img := RenderGui(Gui, nil);
    try
      Check(PVector4Byte(Img.PixelPtr(Img.Width div 2, Img.Height div 2))^.Y > 200, 'it shows the rendered image');
    finally
      Img.Free;
    end;
  finally
    Cam.Free;
    Gui.Free;
  end;
end;

procedure TestStringsAndSoundFiles;
var
  Snd: TD3SoundShader;
  Gui: TD3Gui;
begin
  { string tables (idLangDict) }
  CheckEquals('Test Junction', D3LangString('#str_90001'), 'string from strings/english.lang');
  CheckEquals('Test Junction', D3LangString('#STR_90001'), 'string keys ignore case');
  CheckEquals('#str_99999', D3LangString('#str_99999'), 'unknown string as is');
  CheckEquals('plain', D3LangString('plain'), 'plain text as is');
  Gui := TD3Gui.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 ' +
      'windowDef t { rect 0, 0, 100, 20 text "gui::gui_parm1" } ' +
      'windowDef n { rect 0, 20, 100, 40 text "#str_90002" } }'), 'GUI with string table text');
    Gui.SetState('gui_parm1', '#str_90001');
    CheckEquals('Test Junction', Gui.PropText(Gui.FindWindow('t')), 'GUI state text through the string table');
    CheckEquals('Line one' + #10 + 'Line two', Gui.PropText(Gui.FindWindow('n')), 'GUI text through the string table, new lines');
  finally
    Gui.Free;
  end;

  { sound files: the .ogg of the name first (none in the test PK4), missing
    files dropped, backslashes normalized }
  CheckEquals('sound/test/door.wav', D3SoundFile('sound/test/door.wav'), 'sound file without an .ogg');
  CheckEquals('', D3SoundFile('sound/test/missing.wav'), 'missing sound file');
  Snd := Decls.SoundShader('test_backslash');
  Check(Snd <> nil, 'sound shader test_backslash');
  if Snd <> nil then
  begin
    CheckEquals(1, Snd.Files.Count, 'missing files are dropped');
    if Snd.Files.Count > 0 then
      CheckEquals('sound/test/door.wav', Snd.Files[0], 'backslash path normalized');
  end;
end;

{ Doom 3's compressed copies of normal maps (dds/, "RXGB"): the file names
  of image programs, the copy read for CGE (DXT5, green flipped) and the
  appearance's effect that decodes it. }
procedure TestCompressedNormalMaps;
var
  Url: String;
  Src, Got: TStream;
  A, B: array [0..127 + 16] of Byte;
  App: TAppearanceNode;
  Mime: String;
begin
  { idImage::ImageProgramStringToCompressedFileName (names of the retail data) }
  CheckEquals('textures/test/metal_local', CompressedImageName('textures/test/metal_local.tga'),
    'a plain image''s compressed name');
  CheckEquals('addnormals/models/characters/betruger/betruger_local heightmap  models characters betruger betruger_h 3',
    CompressedImageName('addnormals(models/characters/betruger/betruger_local.tga,heightmap(models/characters/betruger/betruger_h.tga,3))'),
    'an image program''s compressed name: 4 directories, then spaces');
  CheckEquals('addnormals/models/characters/betruger/betruger_local heightmap  models characters betruger betruger_h 3',
    CompressedImageName('addnormals( models/characters/betruger/betruger_local.tga, heightmap( models/characters/betruger/betruger_h.tga, 3 ) )'),
    'the spaces of the material text don''t matter');
  CheckEquals('models/a/b/c/d e_local', CompressedImageName('models/a/b/c/d/e_local.tga'),
    'a deep plain name: spaces after 4 directories');
  CheckEquals('heightmap/textures/a_h_jpg 4_5', CompressedImageName('heightmap(textures/a_h.jpg,4.5)'),
    'dots become underscores, only .tga is taken out');
  if not CompressedNormalMapsAvailable then
  begin
    CheckEquals('', CompressedNormalUrl('textures/test/metal_local.tga'), 'without the CGE plug no compressed normal maps');
    Exit;
  end;
  Url := CompressedNormalUrl('textures/test/metal_local.tga');
  CheckEquals('d3img:/normaldds/textures/test/metal_local.tga.dds', Url, 'the metal normal map has a compressed copy');
  CheckEquals('', CompressedNormalUrl('textures/test/wall_local.tga'), 'the wall normal map has none');
  CheckEquals('', CompressedNormalUrl('_flat'), 'builtin images have none');
  UseCompressedNormalMaps := False;
  CheckEquals('', CompressedNormalUrl('textures/test/metal_local.tga'), 'image_useNormalCompression 0');
  UseCompressedNormalMaps := True;
  { the copy as CGE gets it: DXT5, every block's two colors with their green flipped }
  Src := D3Fs.OpenFile('dds/textures/test/metal_local.dds');
  Got := Download(Url, [], Mime);
  try
    Check((Src <> nil) and (Got <> nil), 'the compressed copy opens');
    if (Src <> nil) and (Got <> nil) then
    begin
      CheckEquals(Src.Size, Got.Size, 'the same size');
      Src.ReadBuffer(A, SizeOf(A));
      Got.ReadBuffer(B, SizeOf(B));
      Check((A[84] = Ord('R')) and (A[85] = Ord('X')), 'the file is RXGB');
      Check((B[84] = Ord('D')) and (B[85] = Ord('X')) and (B[86] = Ord('T')) and (B[87] = Ord('5')), 'CGE gets DXT5');
      Check(CompareMem(@A[128], @B[128], 8), 'the alpha block (x) is the same');
      CheckEquals(PWord(@A[136])^ xor $07E0, PWord(@B[136])^, 'the first color''s green is flipped');
      CheckEquals(PWord(@A[138])^ xor $07E0, PWord(@B[138])^, 'the second color''s green is flipped');
      Check(CompareMem(@A[140], @B[140], 4), 'the color indexes are the same');
    end;
  finally
    Src.Free;
    Got.Free;
  end;
  { the appearance: the compressed texture and the effect that decodes it }
  App := MaterialAppearance('textures/test/door');
  try
    Check(App.Material is TMaterialNode, 'the door is lit');
    if App.Material is TMaterialNode then
      Check((TMaterialNode(App.Material).NormalTexture is TImageTextureNode) and
        (TImageTextureNode(TMaterialNode(App.Material).NormalTexture).FdUrl.Items[0] = Url),
        'the door''s normal map is the compressed copy');
    { the decoding effect, and Doom 3's per vertex light direction
      (VertexLightDirEffect: a vertex and a fragment part) }
    CheckEquals(2, App.FdEffects.Count, 'the door has the decoding and light direction effects');
    if App.FdEffects.Count = 2 then
      CheckEquals(2, TEffectNode(App.FdEffects[1]).FdParts.Count, 'the light direction effect has two parts');
    if App.FdEffects.Count = 1 then
      Check(Pos('PLUG_bump_mapping_normal',
        (TEffectNode(App.FdEffects[0]).FdParts[0] as TEffectPartNode).Contents) > 0,
        'the effect decodes the normal map''s texel');
  finally
    App.Free;
  end;
end;

procedure TestImages;
var
  Img: TCastleImage;
  P: PByte;
begin
  CheckEquals('textures/test/floor_d.tga', FindImageFile('textures/test/floor_d'), 'image without extension');
  CheckEquals('textures/test/floor_d.tga', FindImageFile('textures/test/floor_d.dds'), 'image with another extension');
  CheckEquals('', FindImageFile('textures/test/none'), 'missing image');
  CheckEquals('d3fs:/textures/test/wall_d.tga', ImageProgramUrl('textures/test/wall_d.tga', ikColor),
    'plain image URL');
  CheckEquals('', ImageProgramUrl('_flat', ikNormal), '_flat means no normal map');
  TestCompressedNormalMaps;

  Img := EvaluateImageProgram('heightmap(textures/test/floor_bmp.tga,6)', ikNormal);
  try
    Check(Img <> nil, 'evaluate heightmap()');
    if Img <> nil then
    begin
      CheckEquals(128, Img.Width, 'heightmap width');
      { (20, 20) is on a flat part of a plate: the normal points straight out }
      P := Img.PixelPtr(20, 20);
      Check((Abs(P[0] - 128) <= 2) and (Abs(P[1] - 128) <= 2) and (P[2] >= 250),
        Format('flat heightmap normal, got %d %d %d', [P[0], P[1], P[2]]));
    end;
  finally
    Img.Free;
  end;

  Img := EvaluateImageProgram('addnormals(textures/test/wall_local.tga,heightmap(textures/test/wall_bmp.tga,2))', ikNormal);
  try
    Check((Img <> nil) and (Img.Width = 128), 'evaluate addnormals()');
  finally
    Img.Free;
  end;
end;

procedure TestProc;
var
  Proc: TD3ProcFile;
  M: TD3ProcModel;
  SM: TD3ShadowModel;
begin
  Proc := TD3ProcFile.Create;
  try
    Check(Proc.LoadFromVfs('maps/testmap.proc'), 'load testmap.proc');
    CheckEquals(15, Proc.ModelCount, 'proc model count');
    CheckEquals(2, Proc.NumAreas, 'proc areas');
    CheckEquals(1, Length(Proc.Portals), 'proc portals');
    CheckEquals(2, Length(Proc.Nodes), 'proc nodes (solid above z 2000, the doorway''s plane)');
    CheckEquals(-1, Proc.PointInArea(Vector3(0, 0, 3000)), 'above z 2000: outside every area');
    CheckEquals(0, Proc.Model(0).AreaIndex, '_area0 index');
    M := Proc.FindModel('DOOR_1');
    Check(M <> nil, 'find brush model door_1');
    if M <> nil then
    begin
      CheckEquals(-1, M.AreaIndex, 'door_1 is not an area');
      CheckEquals(12, M.TriangleCount, 'door_1 is a box');
      CheckEquals('textures/test/door', M.Surfaces[0].Material, 'door_1 material (its big faces)');
    end;
    CheckEquals(0, Proc.PointInArea(Vector3(0, 0, 50)), 'point in room A');
    CheckEquals(1, Proc.PointInArea(Vector3(500, 0, 50)), 'point in room B');
    CheckEquals(1, Proc.Portals[0].PositiveArea, 'portal positive side');
    CheckEquals(1, Proc.ShadowModelCount, 'proc shadow models');
    SM := Proc.FindShadowModel('_PRELIGHT_LIGHT_1');
    Check(SM <> nil, 'find shadowModel _prelight_light_1');
    if SM <> nil then
    begin
      CheckEquals(16, Length(SM.Positions), 'prelight volume vertexes');
      CheckEquals(60, Length(SM.Indexes), 'prelight volume indexes');
      CheckEquals(36, SM.NoCaps, 'prelight volume sides (noCaps)');
      CheckEquals(48, SM.NoFrontCaps, 'prelight volume noFrontCaps');
    end;
  finally
    Proc.Free;
  end;
end;

procedure TestMapFile;
var
  MapFile: TD3MapFile;
  E: TD3MapEntity;
begin
  MapFile := TD3MapFile.Create;
  try
    Check(MapFile.LoadFromVfs('maps/testmap.map'), 'load testmap.map');
    CheckEquals(128, MapFile.Entities.Count, 'entity count');
    Check(MapFile.WorldSpawn <> nil, 'worldspawn');
    E := MapFile.FindByName('info_player_start_1');
    Check(E <> nil, 'find player start');
    if E <> nil then
    begin
      CheckNear(-160, E.Origin.X, 'player start x');
      CheckNear(45, E.Angle, 'player start angle');
    end;
    E := MapFile.FindByName('door_1');
    if E <> nil then
    begin
      CheckEquals('func_door', E.ClassName_, 'door classname');
      CheckNear(160, E.FloatValue('speed'), 'door speed');
    end else
      Check(False, 'find door_1');
    E := MapFile.FindByName('crate_1');
    if E <> nil then
      CheckNear(Cos(DegToRad(20)), E.Rotation.Data[0, 0], 'rotation from angle')
    else
      Check(False, 'find crate_1');
  finally
    MapFile.Free;
  end;
  { a light with a model: "light_origin" / "light_rotation" place the light
    (Doom 3's ParseSpawnArgsToRenderLight; delta2a's light_4257) }
  E := TD3MapEntity.Create;
  try
    E.SetValue('origin', '-159 729 -64');
    E.SetValue('rotation', '0 1 0 -1 0 0 0 0 1');
    CheckNear(-64, E.LightOrigin.Z, 'light origin without light_origin');
    CheckNear(1, E.LightRotation.Data[0, 1], 'light rotation without light_rotation');
    E.SetValue('light_origin', '-160 728 -128');
    E.SetValue('light_rotation', '1 0 0 0 1 0 0 0 1');
    CheckNear(-128, E.LightOrigin.Z, 'light_origin');
    CheckNear(-160, E.LightOrigin.X, 'light_origin x');
    CheckNear(-64, E.Origin.Z, 'origin stays the model''s');
    CheckNear(1, E.LightRotation.Data[0, 0], 'light_rotation');
    CheckNear(0, E.LightRotation.Data[0, 1], 'light_rotation over rotation');
  finally
    E.Free;
  end;
  { coordinates: Doom 3 Z up -> CGE Y up }
  Check(TVector3.Equals(D3ToCge(Vector3(1, 2, 3)), Vector3(1, 3, -2)), 'D3ToCge');
  Check(TVector3.Equals(CgeToD3(D3ToCge(Vector3(1, 2, 3))), Vector3(1, 2, 3)), 'CgeToD3 inverts D3ToCge');
end;

procedure TestMd5;
var
  Geometry: TIndexedTriangleSetNode;
  Points, Normals: TVector3List;
  Tangents: TVector4List;
  CgeNormals: TVector3List;
  Shape: TShape;
  Across, Unit_, Same: Boolean;
  UVs: TVector2List;
  TDir: TVector3;
  A, B, C: Integer;
  Facing: Integer;
  Model: TD3Md5Model;
  Anim: TD3Md5Anim;
  Pose: TD3JointArray;
  Positions: array of TVector3;
  Body, I, J, W, Reversed: Integer;
  Corners: array [0..7] of TVector3;
  Tris: TD3IndexArray;
  Closed, Outward: Boolean;
  Weight: TD3Md5Weight;
  Instance: TD3Md5Instance;
  SavedMax: Integer;
begin
  Model := Md5Cache.Model('models/md5/test/blob.md5mesh');
  Check(Model <> nil, 'load blob.md5mesh');
  if Model = nil then
    Exit;
  CheckEquals(7, Length(Model.Joints), 'md5 joints');
  CheckEquals(2, Model.Meshes.Count, 'md5 meshes (the body and the eye)');
  CheckEquals(144, Length(Model.Meshes[0].Verts), 'md5 verts');
  if Model.Meshes.Count > 1 then
  begin
    CheckEquals('models/test/blob_eye', Model.Meshes[1].Shader, 'the eye mesh''s shader');
    CheckEquals(4 * 3, Length(Model.Meshes[1].Tris), 'the eye: its quad, the origin and focus triangles');
  end;
  CheckEquals(72 * 3, Length(Model.Meshes[0].Tris), 'md5 triangle indexes');
  CheckEquals('models/test/blob', Model.Meshes[0].Shader, 'md5 shader');
  Body := Model.JointIndex('body');
  CheckEquals(1, Body, 'joint index of body');
  CheckNear(40, Model.Joints[Body].Position.Z, 'body joint bind position');

  { skinning the bind pose gives the vertexes back }
  SetLength(Positions, Length(Model.Meshes[0].Verts));
  Model.SkinMesh(0, Model.Joints, Positions);
  CheckNear(24, Positions[0].Y, 'first body vertex (CGE Y = Doom 3 Z)');

  Anim := Md5Cache.Anim('models/md5/test/blob_idle.md5anim');
  Check(Anim <> nil, 'load blob_idle.md5anim');
  if Anim = nil then
    Exit;
  CheckEquals(48, Anim.NumFrames, 'anim frames');
  CheckEquals(24, Anim.FrameRate, 'anim frame rate');
  CheckNear(2, Anim.Duration, 'anim duration');
  Pose := nil;
  Anim.FramePose(0, Pose);
  CheckNear(40, Pose[Body].Position.Z, 'frame 0 body height');
  Anim.FramePose(12, Pose);
  CheckNear(42, Pose[Body].Position.Z, 'frame 12 body bobs up 2 units', 0.05);
  Anim.PoseAt(0.25, True, Pose);
  CheckNear(41.41, Pose[Body].Position.Z, 'PoseAt 0.25 s (frame 6)', 0.05);

  { shadow hulls: a joint's matrix places joint-space points like skinning }
  Anim.FramePose(12, Pose);
  for W := 0 to High(Model.Meshes[0].Weights) do
    if Model.Meshes[0].Weights[W].Joint = Body then
    begin
      Weight := Model.Meshes[0].Weights[W];
      CheckVec3(D3ToCge(Pose[Body].Position + QuatRotate(Pose[Body].Orientation, Weight.Position)),
        JointMatrix(Pose[Body]).MultPoint(D3ToCge(Weight.Position)), 'joint matrix = skinning');
      Break;
    end;
  { the hull box is closed (every edge used once each way) and faces out }
  for I := 0 to 7 do
    Corners[I] := Vector3(10 * (I and 1), 4 * ((I shr 1) and 1), 7 * ((I shr 2) and 1));
  Tris := BoxTriangles(Corners);
  CheckEquals(36, Length(Tris), 'box triangles');
  Closed := True;
  Outward := True;
  for I := 0 to 11 do
  begin
    for J := 0 to 2 do
    begin
      Reversed := 0;
      for W := 0 to 35 do
        if (Tris[W] = Tris[I * 3 + (J + 1) mod 3]) and
           (Tris[(W div 3) * 3 + (W mod 3 + 1) mod 3] = Tris[I * 3 + J]) then
          Inc(Reversed);
      if Reversed <> 1 then
        Closed := False;
    end;
    if TVector3.DotProduct(
      TVector3.CrossProduct(Corners[Tris[I * 3 + 1]] - Corners[Tris[I * 3]],
        Corners[Tris[I * 3 + 2]] - Corners[Tris[I * 3]]),
      (Corners[Tris[I * 3]] + Corners[Tris[I * 3 + 1]] + Corners[Tris[I * 3 + 2]]) / 3 -
        Vector3(5, 2, 3.5)) <= 0 then
      Outward := False;
  end;
  Check(Closed, 'hull box is closed');
  Check(Outward, 'hull box faces outward');
  { a closed mesh over the limit casts with its own triangles }
  Check(Model.MeshClosed(0), 'the blob mesh is closed');
  SavedMax := MaxShadowCastingTriangles;
  MaxShadowCastingTriangles := 10;
  Instance := TD3Md5Instance.Create(Model, nil);
  try
    CheckEquals(0, Instance.ShadowHullCount, 'closed blob over the limit: no joint boxes');
    Check(Instance.Scene.CastShadows, 'the closed mesh casts');
  finally
    Instance.Free;
  end;
  { without r_md5ShadowClosed, a mesh over the limit casts with its open
    casters (Doom 3's rule, from each pose) }
  ClosedMeshesCastShadows := False;
  D3Md5OpenCasters := 1;
  Instance := TD3Md5Instance.Create(Model, nil);
  try
    CheckEquals(0, Instance.ShadowHullCount, 'open casters: no joint boxes');
    Check(Instance.Scene.CastShadows and TD3Scene(Instance.Scene).OpenMeshesCast, 'the mesh casts itself');
  finally
    Instance.Free;
  end;
  { or with joint boxes (CD3_MD5_OPEN_CASTERS=0) }
  D3Md5OpenCasters := 0;
  Instance := TD3Md5Instance.Create(Model, nil);
  try
    CheckEquals(6, Instance.ShadowHullCount, 'joint boxes of the blob (not the root)');
    Check(Instance.Scene.CastShadows, 'the boxes cast');
  finally
    D3Md5OpenCasters := -1;
    Instance.Free;
    ClosedMeshesCastShadows := True;
    MaxShadowCastingTriangles := SavedMax;
  end;
  Instance := TD3Md5Instance.Create(Model, nil);
  try
    CheckEquals(0, Instance.ShadowHullCount, 'small meshes cast themselves');
    { the skinning's own normals and tangents (CGE would compute them again
      for every pose, slower): one per vertex, unit, outward on the round
      blob, the same for vertexes at one place (Doom 3's dupVerts);
      tangents across the normals, w -1 where the texture is mirrored }
    Geometry := Instance.MeshShapes[0].Geometry as TIndexedTriangleSetNode;
    Points := (Geometry.Coord as TCoordinateNode).FdPoint.Items;
    Check(Geometry.Normal is TNormalNode, 'md5 meshes have their own normals');
    Check(Geometry.Tangent <> nil, 'md5 meshes have their own tangents');
    Normals := (Geometry.Normal as TNormalNode).FdVector.Items;
    Tangents := (Geometry.Tangent as TTangentNode).FdVector.Items;
    CheckEquals(Points.Count, Normals.Count, 'a normal per vertex');
    CheckEquals(Points.Count, Tangents.Count, 'a tangent per vertex');
    { CGE's own smooth normals of the same shape, for comparison }
    CgeNormals := nil;
    for Shape in Instance.Scene.Shapes.TraverseList(False) do
      if Shape.Geometry = Geometry then
        CgeNormals := Shape.NormalsSmooth(Geometry.Ccw);
    Check(CgeNormals <> nil, 'CGE''s smooth normals of the mesh');
    Across := True;
    Unit_ := True;
    Facing := 0;
    for I := 0 to Points.Count - 1 do
    begin
      if Abs(Normals.L[I].Length - 1) > 1e-3 then
        Unit_ := False;
      if (CgeNormals <> nil) and (I < CgeNormals.Count) and
         (TVector3.DotProduct(Normals.L[I], CgeNormals.L[I].Normalize) > 0.3) then
        Inc(Facing);
      if (Abs(TVector3.DotProduct(Tangents.L[I].XYZ, Normals.L[I])) > 1e-3) or (Abs(Tangents.L[I].W) <> 1) then
        Across := False;
    end;
    Check(Unit_, 'unit normals');
    CheckEquals(Points.Count, Facing, 'the normals point out of their faces');
    Check(Across, 'tangents across the normals');
    Same := True;
    for I := 0 to Points.Count - 1 do
      for J := 0 to I - 1 do
        if TVector3.Equals(Points.L[I], Points.L[J], 1e-4) and
           not TVector3.Equals(Normals.L[I], Normals.L[J], 1e-3) then
          Same := False;
    Check(Same, 'one normal at each place');
    { the bitangent, as the shaders make it, goes along the texture }
    Same := True;
    UVs := (Geometry.TexCoord as TTextureCoordinateNode).FdPoint.Items;
    for I := 0 to Geometry.FdIndex.Count div 3 - 1 do
    begin
      A := Geometry.FdIndex.Items[I * 3];
      B := Geometry.FdIndex.Items[I * 3 + 1];
      C := Geometry.FdIndex.Items[I * 3 + 2];
      TDir := (Points.L[C] - Points.L[A]) * (UVs.L[B].X - UVs.L[A].X) -
        (Points.L[B] - Points.L[A]) * (UVs.L[C].X - UVs.L[A].X);
      if (UVs.L[B].X - UVs.L[A].X) * (UVs.L[C].Y - UVs.L[A].Y) <
         (UVs.L[C].X - UVs.L[A].X) * (UVs.L[B].Y - UVs.L[A].Y) then
        TDir := -TDir;
      if TVector3.DotProduct(TVector3.CrossProduct(Normals.L[A], Tangents.L[A].XYZ) * Tangents.L[A].W,
         TDir) <= 0 then
        Same := False;
    end;
    Check(Same, 'the bitangents follow the texture');
  finally
    Instance.Free;
  end;
end;

procedure TestTrianglesClosed;
const
  { a tetrahedron, faces counter-clockwise from outside }
  Tetra: array [0..11] of Int32 = (0, 2, 1, 0, 1, 3, 1, 2, 3, 2, 0, 3);
var
  P: array [0..3] of TVector3;
begin
  P[0] := Vector3(0, 0, 0);
  P[1] := Vector3(10, 0, 0);
  P[2] := Vector3(0, 10, 0);
  P[3] := Vector3(0, 0, 10);
  Check(TrianglesClosed(P, Tetra), 'a tetrahedron is closed');
  Check(not TrianglesClosed(P, Slice(Tetra, 9)), 'three of its faces are open');
  { degenerate triangles are left out, like CGE's shadow casters: the two
    faces left are one triangle seen from both sides, closed }
  P[3] := Vector3(0, 0, 0);
  Check(TrianglesClosed(P, Tetra), 'degenerate faces are left out');
end;

procedure TestJointMods;
var
  Model: TD3Md5Model;
  Body, Head: TD3Md5Instance;
  P: TVector3;
begin
  { Doom 3 angles: yaw turns forward (+x) left (+y), pitch looks down }
  CheckVectorNear(Vector3(0, 1, 0), QuatRotate(QuatFromAngles(0, 90, 0), Vector3(1, 0, 0)), 'yaw 90 turns +x to +y');
  CheckVectorNear(Vector3(Cos(DegToRad(30)), 0, -Sin(DegToRad(30))),
    QuatRotate(QuatFromAngles(30, 0, 0), Vector3(1, 0, 0)), 'pitch 30 looks down');
  Model := Md5Cache.Model('models/md5/test/blob.md5mesh');
  if Model = nil then
    Exit;
  Body := TD3Md5Instance.Create(Model, nil);
  Head := TD3Md5Instance.Create(Model, nil);
  try
    { JOINTMOD_WORLD on "body": the subtree turns about the joint }
    Body.SetJointMod(Model.JointIndex('body'), QuatFromAngles(0, 90, 0));
    Body.Update(0);
    Check(Body.JointPosition('arm_l', P), 'arm_l joint');
    { arm_l is (0, 22, 20) from body (0, 0, 40): turned to (-22, 0, 20) }
    CheckVectorNear(D3ToCge(Vector3(-22, 0, 60)), P, 'a joint mod turns the joints under it');
    Check(Body.JointPosition('body', P), 'body joint');
    CheckVectorNear(D3ToCge(Vector3(0, 0, 40)), P, 'the turned joint stays in place');
    { copy_joint: the head's "body" takes the body's local rotation }
    Check(Head.AddCopyJoint(Body, 'body', 'body'), 'add a copy joint');
    Check(not Head.AddCopyJoint(Body, 'body', 'no_such_joint'), 'a missing joint is refused');
    Head.Update(0);
    CheckVectorNear(Vector3(0, 1, 0), QuatRotate(Head.Pose[Model.JointIndex('body')].Orientation, Vector3(1, 0, 0)),
      'the copied joint turned like the body''s');
    Body.ClearJointMods;
    Body.Update(0);
    Head.Update(0);
    CheckVectorNear(Vector3(1, 0, 0), QuatRotate(Head.Pose[Model.JointIndex('body')].Orientation, Vector3(1, 0, 0)),
      'cleared mods: back to the animation');
  finally
    Head.Free;
    Body.Free;
  end;
end;

function FindSurface(const M: TD3StaticModel; const Material: String): TD3StaticSurface;
var
  S: TD3StaticSurface;
begin
  for S in M.Surfaces do
    if S.Material = Material then
      Exit(S);
  Result := nil;
end;

{ Normal of a surface's first triangle (counter-clockwise = front). }
function FirstNormal(const S: TD3StaticSurface): TVector3;
begin
  Result := TVector3.CrossProduct(S.Positions[S.Indexes[1]] - S.Positions[S.Indexes[0]],
    S.Positions[S.Indexes[2]] - S.Positions[S.Indexes[0]]).Normalize;
end;

procedure TestCollisionModel;
var
  Cm: TD3CollisionFile;
  W: TD3CollisionModel;
  Coords: TVector3List;
  Indexes: TInt32List;
  I, ClipPolys, MonsterClipPolys, Fan: Integer;
  LadderN: TVector3;
  LadderGap: Single;
  LadderV: TVector3;
  P: TD3CmPolygon;
  Found: Boolean;
begin
  Check(Decls.Material('textures/common/clip').BlocksPlayer, 'playerclip blocks the player');
  Check(not Decls.Material('textures/common/monster_clip').BlocksPlayer, 'monsterclip does not');
  Check(Decls.Material('textures/test/wall').BlocksPlayer, 'a plain material is solid');
  Check(Decls.Material('textures/common/clip').IsInvisible, 'clip is not drawn');

  Cm := TD3CollisionFile.Create;
  try
    Check(Cm.LoadFromVfs('maps/testmap.cm'), 'load testmap.cm');
    CheckEquals(22, Cm.ModelCount, 'cm models (world + 12 brush entities + 8 triggers + a force field)');
    CheckEquals(1234567890, Cm.Crc, 'cm crc');
    W := Cm.World;
    Check((W <> nil) and (W.Name = 'worldMap'), 'worldMap model');
    if W = nil then
      Exit;
    CheckEquals(1, W.NodeCount, 'one leaf node');
    CheckEquals(22, Length(W.Brushes), 'brushes (playerclip, ladder + 20 solid)');
    { the ladder up the balcony's west face (x 712..720, y 160..192, z 0..96):
      its front looks -x; found from the floor in front of it walking east,
      not walking away, not from beside it }
    Check(Decls.Material('textures/common/ladder').Ladder, 'ladder material flag');
    Check(Decls.Material('textures/common/ladder').BlocksPlayer, 'ladder blocks the player');
    CheckEquals(6, W.LadderCount, 'ladder polygons');
    Check(W.LadderAhead(Vector3(695, 176, 0), Vector3(1, 0, 0), 16, 74, 2, LadderN, LadderGap),
      'ladder ahead walking east');
    CheckNear(-1, LadderN.X, 'ladder normal');
    CheckNear(1, LadderGap, 'ladder gap');
    Check(not W.LadderAhead(Vector3(695, 176, 0), Vector3(-1, 0, 0), 16, 74, 48, LadderN, LadderGap),
      'no ladder walking away');
    Check(not W.LadderAhead(Vector3(650, 176, 0), Vector3(1, 0, 0), 16, 74, 2, LadderN, LadderGap),
      'no ladder 46 units away on the floor');
    Check(W.LadderAhead(Vector3(650, 176, 0), Vector3(1, 0, 0), 16, 74, 48, LadderN, LadderGap),
      'ladder within 48 off the floor');
    Check(not W.LadderAhead(Vector3(695, 240, 0), Vector3(1, 0, 0), 16, 74, 2, LadderN, LadderGap),
      'no ladder beside it');
    Check(not W.LadderAhead(Vector3(695, 176, 100), Vector3(1, 0, 0), 16, 74, 2, LadderN, LadderGap),
      'no ladder over its top');
    { slopes (idPhysics_Player::WalkMove, CheckGround): 30 degrees up is
      walked cos 30 slower from above, along it at full speed; 45 degrees is
      walkable, 50 isn't: it slides, at most 150 a second down }
    CheckNear(0.866, D3SlopeScale(Vector3(-0.5, 0, 0.866), Vector3(140, 0, 0)), 'slope: up 30 degrees', 0.001);
    CheckNear(1, D3SlopeScale(Vector3(-0.5, 0, 0.866), Vector3(0, 140, 0)), 'slope: across it', 0.001);
    CheckNear(1, D3SlopeScale(Vector3(0, 0, 1), Vector3(140, 0, 0)), 'slope: flat', 0.001);
    Check(not D3TooSteep(Vector3(0.7071, 0, 0.7071)), 'slope: 45 degrees is walkable');
    Check(D3TooSteep(Vector3(0.766, 0, 0.643)), 'slope: 50 degrees is not');
    LadderV := Vector3(-100, 20, 0);
    D3SteepTic(LadderV, Vector3(0.8, 0, 0.6), 1 / 60);
    CheckNear(8.528, LadderV.X, 'steep slope: the first tic down', 0.01);
    CheckNear(20, LadderV.Y, 'steep slope: across it stays', 0.01);
    for I := 1 to 60 do
      D3SteepTic(LadderV, Vector3(0.8, 0, 0.6), 1 / 60);
    CheckNear(112.5, LadderV.X, 'steep slope: at most 150 down', 0.01);
    { idPhysics_Player::LadderMove at a walk (140): climbing speeds up by a
      sixth of the wish a tic, up to 100; strafing is a steady sixth of twice
      the walk; no keys stop it }
    LadderN := Vector3(-1, 0, 0);
    LadderV := TVector3.Zero;
    D3LadderTic(LadderV, LadderN, Vector3(0, 0, 126), 1 / 60);
    CheckNear(21, LadderV.Z, 'ladder: the first tic up', 0.01);
    CheckNear(100, LadderV.X, 'ladder: towards it', 0.01);
    for I := 1 to 10 do
      D3LadderTic(LadderV, LadderN, Vector3(0, 0, 126), 1 / 60);
    CheckNear(100, LadderV.Z, 'ladder: the fastest climb', 0.01);
    for I := 1 to 10 do
      D3LadderTic(LadderV, LadderN, Vector3(0, 280, 0), 1 / 60);
    CheckNear(46.67, LadderV.Y, 'ladder: strafing', 0.01);
    CheckNear(0, LadderV.Z, 'ladder: no climb while strafing', 0.01);
    D3LadderTic(LadderV, LadderN, TVector3.Zero, 1 / 60);
    CheckNear(0, LadderV.Y, 'ladder: no keys, no strafing', 0.01);
    if Length(W.Brushes) > 0 then
    begin
      CheckEquals(6, Length(W.Brushes[0].Planes), 'brush sides');
      CheckEquals('playerclip', W.Brushes[0].Contents, 'brush contents');
      CheckNear(-120, W.Brushes[0].Maxs.X, 'brush bounds');
    end;
    Check(Cm.FindModel('DOOR_1') <> nil, 'brush entity collision model');

    ClipPolys := 0;
    MonsterClipPolys := 0;
    Fan := 0;
    for P in W.Polygons do
    begin
      if P.Material = 'textures/common/clip' then
        Inc(ClipPolys);
      if P.Material = 'textures/common/monster_clip' then
        Inc(MonsterClipPolys);
      if Decls.Material(P.Material).BlocksPlayer then
        Inc(Fan, Length(P.Verts) - 2);
    end;
    CheckEquals(6, ClipPolys, 'playerclip box polygons');
    CheckEquals(6, MonsterClipPolys, 'monsterclip box polygons');

    { the first polygon is room A's west wall: vertexes 0 1 2 3 from edges 1..4 }
    CheckEquals(4, Length(W.Polygons[0].Verts), 'quad polygon');
    Check((W.Polygons[0].Verts[0] = 0) and (W.Polygons[0].Verts[1] = 1) and
      (W.Polygons[0].Verts[2] = 2) and (W.Polygons[0].Verts[3] = 3), 'polygon vertexes from edges');
    { every polygon's vertexes lie on its plane, also through reversed edges }
    Found := True;
    for P in W.Polygons do
      for I := 0 to High(P.Verts) do
        if Abs(TVector3.DotProduct(P.Normal, W.Vertices[P.Verts[I]]) - P.Dist) > 0.01 then
          Found := False;
    Check(Found, 'polygon vertexes are on their planes (signed edges decoded)');

    W.PlayerTriangles(Coords, Indexes);
    try
      CheckEquals(3 * Fan, Indexes.Count,
        'player collision triangles: the polygons whose material blocks the player');
    finally
      Coords.Free;
      Indexes.Free;
    end;
  finally
    Cm.Free;
  end;
end;

{ The 4 side planes of a 90 degree view from Eye along a horizontal CGE
  direction (X or Z axis), inside = dot(n, p) + w >= 0. }
function ViewPlanes(const Eye, Dir: TVector3): TD3PlaneArray;
var
  Side, Up: TVector3;
  N: array [0..3] of TVector3;
  I: Integer;
begin
  Up := Vector3(0, 1, 0);
  Side := TVector3.CrossProduct(Dir, Up);
  N[0] := (Dir + Side).Normalize;
  N[1] := (Dir - Side).Normalize;
  N[2] := (Dir + Up).Normalize;
  N[3] := (Dir - Up).Normalize;
  SetLength(Result, 4);
  for I := 0 to 3 do
    Result[I] := Vector4(N[I], -TVector3.DotProduct(N[I], Eye));
end;

{ The eye outside every area: all areas visible, like Doom 3
  (TDoom3Map.OutsideAllAreas), or what the last area sees without it. }
procedure TestOutsideAllAreas;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Camera: TCastleCamera;
begin
  World := TCastleRootTransform.Create(nil);
  try
    Map := TDoom3Map.Create(World);
    World.Add(Map);
    { UpdateVisibility asks for the camera's world position }
    Camera := TCastleCamera.Create(World);
    World.Add(Camera);
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for outside views');
    Check(Map.AreaCount >= 2, 'testmap has two areas or more');
    Camera.ProjectionMatrix := PerspectiveProjectionMatrixDeg(60, 1, 1, 10000);

    { in room A, looking at its south-west corner (away from the door) }
    Camera.SetView(D3ToCge(Vector3(-160, -160, 40)), D3ToCge(Vector3(-1, -1, 0)).Normalize,
      Vector3(0, 1, 0));
    Map.UpdateVisibility(Camera);
    CheckEquals(1, Map.VisibleAreaCount, 'room A looking away from the door: one area');

    { high above the map: outside every area }
    Camera.SetView(D3ToCge(Vector3(0, 0, 3000)), Vector3(0, -1, 0), Vector3(0, 0, -1));
    CheckEquals(-1, Map.AreaAt(Camera.Translation), 'the eye is outside every area');
    Check(Map.OutsideAllAreas, 'all areas outside by default');
    Map.UpdateVisibility(Camera);
    CheckEquals(Map.AreaCount, Map.VisibleAreaCount, 'outside: all areas visible');

    Map.OutsideAllAreas := False;
    Map.UpdateVisibility(Camera);
    Check(Map.VisibleAreaCount < Map.AreaCount, 'r_outsideAllAreas 0: only what the last area sees');
  finally FreeAndNil(World) end;
end;

procedure TestPortals;
var
  Proc: TD3ProcFile;
  V: TD3PortalVisibility;
  EyeA, EyeB: TVector3;
  Poly: TD3PointArray;
  Areas: TD3IntArray;
  Door: TD3IntArray;
  DoorBox: TBox3D;
  Around: TD3BoolArray;
  Ent: TD3MapEntity;
begin
  { clipping a square by a plane keeps the inside half }
  Poly := ClipPolygon([Vector3(-1, 0, -1), Vector3(1, 0, -1), Vector3(1, 0, 1), Vector3(-1, 0, 1)],
    Vector4(1, 0, 0, 0));
  CheckEquals(4, Length(Poly), 'clipped square has 4 corners');
  CheckNear(0, Poly[0].X, 'clipped square starts at the plane');

  Proc := TD3ProcFile.Create;
  try
    Proc.LoadFromVfs('maps/testmap.proc');
    V := TD3PortalVisibility.Create(Proc);
    try
      CheckEquals(2, V.AreaCount, 'portal areas');
      CheckEquals(1, V.PortalCount, 'portals');
      { room A, eye height, looking at the doorway (+X) }
      EyeA := D3ToCge(Vector3(150, 0, 60));
      V.Compute(EyeA, 0, ViewPlanes(EyeA, Vector3(1, 0, 0)));
      CheckEquals(2, V.VisibleCount, 'room B is seen through the doorway');
      V.Compute(EyeA, 0, ViewPlanes(EyeA, Vector3(-1, 0, 0)));
      CheckEquals(1, V.VisibleCount, 'looking away: only room A');
      Check(V.AreaVisible[0] and not V.AreaVisible[1], 'looking away: area 0 only');
      { looking along +Z (Doom 3 -Y): the doorway is outside the view }
      V.Compute(EyeA, 0, ViewPlanes(EyeA, Vector3(0, 0, 1)));
      CheckEquals(1, V.VisibleCount, 'doorway outside the frustum');
      { a closed door closes the portal }
      V.PortalClosed[0] := True;
      V.Compute(EyeA, 0, ViewPlanes(EyeA, Vector3(1, 0, 0)));
      CheckEquals(1, V.VisibleCount, 'closed portal hides room B');
      V.PortalClosed[0] := False;
      { from room B looking back }
      EyeB := D3ToCge(Vector3(500, 0, 60));
      V.Compute(EyeB, 1, ViewPlanes(EyeB, Vector3(-1, 0, 0)));
      CheckEquals(2, V.VisibleCount, 'room A is seen from room B');
      { far to the side in room B the doorway is outside a narrow view }
      EyeB := D3ToCge(Vector3(500, -350, 60));
      V.Compute(EyeB, 1, ViewPlanes(EyeB, Vector3(0, 0, 1)));
      CheckEquals(1, V.VisibleCount, 'doorway not in view from the side');
      { no planes, outside the map }
      V.Compute(EyeA, -1, []);
      CheckEquals(2, V.VisibleCount, 'outside the map: everything');
      { the portal's sides are known: the flow passes it only towards the
        eye's side, so it never comes back through it (2 calls: room A,
        room B), and sees the same areas as the flow through every portal }
      CheckEquals(1, V.KnownSideCount, 'the side of the portal is known');
      V.Compute(EyeA, 0, ViewPlanes(EyeA, Vector3(1, 0, 0)));
      CheckEquals(2, V.FlowCalls, 'the flow does not come back through the doorway');
      V.UseSides := False;
      { (without Doom 3's portal stack, which stops it on its own) }
      V.UseStack := False;
      V.Compute(EyeA, 0, ViewPlanes(EyeA, Vector3(1, 0, 0)));
      CheckEquals(2, V.VisibleCount, 'the flow through every portal sees the same');
      Check(V.FlowCalls > 2, 'the flow through every portal comes back');
      V.UseStack := True;
      V.Compute(EyeA, 0, ViewPlanes(EyeA, Vector3(1, 0, 0)));
      CheckEquals(2, V.VisibleCount, 'with the portal stack the same areas');
      CheckEquals(2, V.FlowCalls, 'with the portal stack it never comes back');
      V.UseSides := True;
      { all around (the dormancy set): the eye in CGE coordinates }
      Around := nil;
      V.ComputeAround(EyeA, 0, Around);
      Check((Length(Around) = 2) and Around[0] and Around[1], 'all around: both rooms');
      CheckEquals(2, V.FlowCalls, 'all around: 2 flow calls');
      { connected areas (idRenderWorld::AreasAreConnected): through the
        open doorway both rooms, through the closed door only the eye's }
      V.ConnectedAreas(1, Around);
      Check((Length(Around) = 2) and Around[0] and Around[1], 'connected: both rooms');
      V.PortalClosed[0] := True;
      V.ConnectedAreas(1, Around);
      Check(Around[1] and not Around[0], 'connected: a closed door separates the rooms');
      V.PortalClosed[0] := False;
      V.ConnectedAreas(-1, Around);
      Check(not Around[0] and not Around[1], 'connected: outside every area, none');
      { a map entity's name follows its pairs (it is kept between asks) }
      Ent := TD3MapEntity.Create;
      try
        Ent.SetValue('name', 'first');
        Check(Ent.Name = 'first', 'entity name');
        Ent.SetValue('name', 'second');
        Check(Ent.Name = 'second', 'entity name after a change');
        Ent.Pairs.Values['name'] := 'third';
        Check(Ent.Name = 'third', 'entity name after a change of the pairs');
      finally
        Ent.Free;
      end;
      { lights reach areas through nearby portals only }
      Areas := V.AreasWithinRadius(D3ToCge(Vector3(0, 0, 160)), 320, 0);
      CheckEquals(2, Length(Areas), 'a light near the doorway reaches room B');
      Areas := V.AreasWithinRadius(D3ToCge(Vector3(-200, 200, 64)), 200, 0);
      CheckEquals(1, Length(Areas), 'a light far from the doorway stays in room A');
      { the door's box contains the portal }
      DoorBox := TBox3D.Empty;
      DoorBox.Include(D3ToCge(Vector3(244, -64, -16)));
      DoorBox.Include(D3ToCge(Vector3(284, 64, 128)));
      Door := V.PortalsInBox(DoorBox);
      CheckEquals(1, Length(Door), 'door box contains the portal');
    finally
      V.Free;
    end;
  finally
    Proc.Free;
  end;
end;

function EvalExpr(const Text: String; const Time: Single = 0): Single;
var
  E: TD3Expr;
  Ctx: TD3ExprContext;
begin
  E := ParseD3ExpressionString(Text, @Decls.Table);
  if E = nil then
    Exit(-999);
  try
    Ctx := DefaultExprContext;
    Ctx.Time := Time;
    Ctx.Parms[0] := 0.5;
    Ctx.Parms[5] := 3;
    Result := E.Eval(Ctx);
  finally
    E.Free;
  end;
end;

procedure TestExpressions;
var
  T: TD3Table;
  M: TD3Material;
  Ctx: TD3ExprContext;
  C: TVector4;
  E: TD3Expr;
begin
  CheckNear(7, EvalExpr('1 + 2 * 3'), 'precedence: * before +');
  CheckNear(9, EvalExpr('( 1 + 2 ) * 3'), 'parentheses');
  CheckNear(1, EvalExpr('7 % 3'), 'modulo');
  CheckNear(-2, EvalExpr('-2'), 'unary minus');
  CheckNear(1, EvalExpr('2 > 1 && 3 >= 3'), 'comparisons and &&');
  CheckNear(0, EvalExpr('1 == 2 || 0'), '== and ||');
  CheckNear(3, EvalExpr('time*2', 1.5), 'time without spaces');
  CheckNear(1.5, EvalExpr('Parm0 * parm5'), 'parms, case-insensitive');
  CheckNear(0, EvalExpr('3 / 0'), 'division by zero is 0');
  Check(EvalExpr('1 +') = -999, 'syntax error gives nil');
  E := ParseD3ExpressionString('0.5 * 2', @Decls.Table);
  try
    Check((E <> nil) and E.IsConstant, 'constant expression');
  finally
    E.Free;
  end;
  E := ParseD3ExpressionString('sinTable[ time ]', @Decls.Table);
  try
    Check((E <> nil) and not E.IsConstant, 'table of time is not constant');
  finally
    E.Free;
  end;
  { "sound": the entity's sound amplitude (lights/squareishlight_snd) }
  E := ParseD3ExpressionString('sound * Parm0', @Decls.Table);
  try
    Check(E <> nil, 'sound parses');
    if E <> nil then
    begin
      Check(E.UsesTime, 'sound changes with time');
      Ctx := DefaultExprContext;
      CheckNear(0, E.Eval(Ctx), 'no sound: 0');
      Ctx.Sound := 0.5;
      Ctx.Parms[0] := 0.8;
      CheckNear(0.4, E.Eval(Ctx), 'sound amplitude times parm0');
    end;
  finally
    E.Free;
  end;

  CheckEquals(3, Decls.DeclCount(dtTable), 'table decls');
  T := Decls.Table('testStrobeTable');
  Check(T <> nil, 'table testStrobeTable');
  if T <> nil then
  begin
    CheckEquals(9, Length(T.Values), 'table values + the wrap copy');
    CheckNear(1, T.Lookup(0), 'lookup 0');
    CheckNear(0.2, T.Lookup(0.25), 'lookup 0.25 (index 2)');
    CheckNear(0.6, T.Lookup(0.3125), 'lookup interpolates (index 2.5)');
    CheckNear(0.2, T.Lookup(1.25), 'lookup wraps');
    CheckNear(0.2, T.Lookup(-0.75), 'lookup wraps negative');
  end;
  T := Decls.Table('testFlickerTable');
  if T <> nil then
  begin
    Check(T.Snap, 'snap table');
    CheckNear(0.3, T.Lookup(0.35), 'snap: no interpolation (index 3.5)');
  end else
    Check(False, 'table testFlickerTable');
  CheckNear(1, EvalExpr('sinTable[0.25]'), 'sinTable[0.25] = 1');

  M := Decls.Material('lights/test_strobe');
  Check(M.StageColorAnimated, 'strobe light shader is animated');
  Ctx := DefaultExprContext;
  Ctx.Parms[0] := 0.25;
  Ctx.Time := 0.125; { table index 0.25 -> 0.2 }
  C := M.EvalStageColor(Ctx);
  CheckNear(0.05, C.X, 'strobe red = table * parm0');
  CheckNear(1, C.W, 'alpha defaults to 1');

  M := Decls.Material('lights/test_pulse');
  Ctx := DefaultExprContext;
  Ctx.Parms[1] := 0.5;
  Ctx.Time := 0.5; { sinTable[0.25] = 1 }
  C := M.EvalStageColor(Ctx);
  CheckNear(0.5, C.Y, 'pulse green (expression ends before a // comment)');

  M := Decls.Material('lights/test_ambient');
  Check(not M.StageColorAnimated, '"colored" is not animated');
  Ctx := DefaultExprContext;
  Ctx.Parms[2] := 0.3;
  CheckNear(0.3, M.EvalStageColor(Ctx).Z, '"colored" uses parm2');
  M := Decls.Material('lights/test_white');
  CheckNear(1, M.EvalStageColor(Ctx).Z, 'a stage without color registers is white');
  M := Decls.Material('textures/test/floor');
  Check(M.StageColorExpr[0] = nil, 'diffuse stages have no light color');
end;

procedure CheckVec(const Expected, Actual: TVector3; const What: String);
begin
  Check(TVector3.Equals(Expected, Actual, 0.01),
    Format('%s: expected %s, got %s', [What, Expected.ToString, Actual.ToString]));
end;

{ All lights share one Effect with per-light matrices and profiles when
  CGE supports custom fields on lights; otherwise an effect each. }
procedure TestSharedLightEffects;
var
  Shared: TD3SharedLightEffects;
  A, B, C: TPointLightNode;
  M: TMatrix4;
  Field: TX3DField;
  PointProfile, ProjectedProfile: TD3LightProfile;
begin
  FillChar(Shared, SizeOf(Shared), 0);
  M := PointLightMatrix(Vector3(10, 20, 30), TMatrix3.Identity, Vector3(100, 200, 50));
  PointProfile := LightProfile('lights/squarelight1.tga', 'makeintensity(lights/squarelight1a.tga)', False);
  ProjectedProfile := LightProfile('lights/round.tga', 'lights/projfalloff.tga', True);
  A := TPointLightNode.Create;
  B := TPointLightNode.Create;
  C := TPointLightNode.Create;
  try
    SetLightVolume(A, Shared, 0, M, PointProfile);
    SetLightVolume(B, Shared, 1, M, PointProfile);
    SetLightVolume(C, Shared, 2, M, ProjectedProfile);
    CheckEquals(1, A.FdEffects.Count, 'light A has one effect');
    CheckEquals(1, C.FdEffects.Count, 'light C has one effect');
    if SharedLightEffectsAvailable then
    begin
      { the profile is in uniforms: one program whatever the lights' images }
      Check(A.FdEffects[0] = C.FdEffects[0], 'projected and point lights share their effect');
      Field := A.Field('d3_light_norm_');
      Check((Field is TSFFloat) and (TSFFloat(Field).Value > 15), 'light A norm: square');
      Field := C.Field('d3_light_norm_');
      Check((Field is TSFFloat) and (TSFFloat(Field).Value < 3), 'light C norm: round');
      Field := C.Field('d3_light_fall_');
      Check(Field is TSFMatrix3f, 'light C has the d3_light_fall_ field');
      if Field is TSFMatrix3f then
        CheckNear(ProjectedProfile.Falloff[4], TSFMatrix3f(Field).Value.Data[1, 1],
          'light C falloff sample 4 in the matrix');
      Field := A.Field('d3_light_proj_');
      Check(Field is TSFMatrix3f, 'light A has the d3_light_proj_ field');
      Check(A.FdEffects[0] = B.FdEffects[0], 'point lights share their effect');
      Field := A.Field('d3_light_matrix_');
      Check(Field is TSFMatrix4f, 'light A has the d3_light_matrix_ field');
      if Field is TSFMatrix4f then
        Check(TMatrix4.PerfectlyEquals(M, TSFMatrix4f(Field).Value), 'light A field holds its matrix');
      Check(Pos('d3_light_matrix_<Light>',
        (TEffectNode(A.FdEffects[0]).FdParts[0] as TEffectPartNode).Contents) > 0,
        'shared code uses the <Light> uniform');
    end else
    begin
      Check(A.FdEffects[0] <> B.FdEffects[0], 'without CGE support, an effect each');
      Check(A.FdEffects[0] <> C.FdEffects[0], 'projected and point lights have different effects');
    end;

    { "nospecular" lights: the specular scale of the shared code is a
      per-light uniform (CGE change AF's light_specular_scale plug) }
    if SharedLightEffectsAvailable and LightSpecularScaleAvailable then
    begin
      Field := A.Field('d3_light_spec_');
      Check((Field is TSFFloat) and (TSFFloat(Field).Value = 1), 'light A has highlights');
      FreeAndNil(B);
      B := TPointLightNode.Create;
      SetLightVolume(B, Shared, 1, M, PointProfile, True);
      Field := B.Field('d3_light_spec_');
      Check((Field is TSFFloat) and (TSFFloat(Field).Value = 0), 'a nospecular light: specular scale 0');
      Check(A.FdEffects[0] = B.FdEffects[0], 'lights with and without highlights share their effect');
      Check(Pos('PLUG_light_specular_scale',
        (TEffectNode(A.FdEffects[0]).FdParts[0] as TEffectPartNode).Contents) > 0,
        'the shared code scales the specular term');
    end;

    { r_sharedLightEffects 0 }
    SharedLightEffects := False;
    try
      SetLightVolume(B, Shared, 1, M, PointProfile);
      Check(A.FdEffects[0] <> B.FdEffects[0], 'r_sharedLightEffects 0: an effect each');
      if LightSpecularScaleAvailable then
      begin
        Check(Pos('specular_scale *= 1.0 * max(dot(normal_eye, light_dir), 0.0)',
          (TEffectNode(B.FdEffects[0]).FdParts[0] as TEffectPartNode).Contents) > 0,
          'an own effect with highlights scales them by the light''s angle');
        SetLightVolume(C, Shared, 2, M, PointProfile, True);
        Check(Pos('specular_scale = 0.0',
          (TEffectNode(C.FdEffects[0]).FdParts[0] as TEffectPartNode).Contents) > 0,
          'an own effect of a nospecular light turns the specular term off');
      end;
    finally
      SharedLightEffects := True;
    end;
  finally
    FreeAndNil(A);
    FreeAndNil(B);
    FreeAndNil(C);
  end;
end;

{ Exact light images (CGE change AI): the projection images in one atlas,
  a tile per light, the atlas a field of the shared light effect. }
procedure TestLightAtlas;
var
  Shared: TD3SharedLightEffects;
  A, B: TPointLightNode;
  M: TMatrix4;
  Field: TX3DField;
  Profile: TD3LightProfile;
  Round_, Square, Missing: TVector4;
  Effect: TEffectNode;
  Mat: TD3Material;
  Ctx: TD3ExprContext;
  T: TMatrix3;
begin
  LightAtlasClear;
  try
    if not LightImagesAvailable then
    begin
      Check(not LightAtlasOn, 'no light image atlas without CGE change AI');
      Exit;
    end;
    Check(LightAtlasOn, 'the light image atlas is on');
    LightAtlasAdd('lights/round.tga');
    LightAtlasAdd('lights/squarelight1.tga');
    LightAtlasAdd('LIGHTS/round.tga');
    LightAtlasAdd('lights/no_such_light.tga');
    LightAtlasAdd('');
    { a built-in image: not a file, left to the profile }
    LightAtlasAdd('_noFalloff');
    { an effect made before the build gets the atlas by it }
    FillChar(Shared, SizeOf(Shared), 0);
    M := PointLightMatrix(Vector3(10, 20, 30), TMatrix3.Identity, Vector3(100, 200, 50));
    Profile := LightProfile('lights/round.tga', '', False);
    A := TPointLightNode.Create;
    B := TPointLightNode.Create;
    try
      SetLightVolume(A, Shared, 0, M, Profile);
      LightAtlasBuild;
      CheckEquals(2, LightAtlasCount, 'light atlas: 2 images (the same name once)');
      CheckEquals(1, LightAtlasMissing, 'light atlas: 1 image missing');
      Check((LightAtlasTileSize >= 32) and (LightAtlasTileSize <= 256), 'light atlas tile size');
      CheckEquals(2 * LightAtlasTileSize, LightAtlasWidth, 'light atlas: 2 columns');
      Round_ := LightAtlasTile('lights/round.tga');
      Square := LightAtlasTile('Lights/SquareLight1.tga');
      Missing := LightAtlasTile('lights/no_such_light.tga');
      Check(Round_.Z > 0, 'the round image has a tile');
      Check(Square.Z > 0, 'the square image has a tile');
      Check(not TVector4.PerfectlyEquals(Round_, Square), 'two images, two tiles');
      Check(Missing.Z = 0, 'a missing image has no tile (the profile)');
      CheckNear(LightAtlasTileSize / LightAtlasWidth, Round_.Z, 'a tile''s width in the atlas');

      Effect := TEffectNode(A.FdEffects[0]);
      Check(Effect.SharedUniforms, 'the light effect shares its uniforms');
      Field := Effect.Field('d3_light_atlas');
      Check((Field is TSFNode) and (TSFNode(Field).Value is TImageTextureNode) and
        TImageTextureNode(TSFNode(Field).Value).IsTextureImage,
        'the effect made before the build has the atlas texture');
      Field := Effect.Field('d3_light_atlas_inset');
      Check(Field is TSFFloat, 'the effect has the atlas inset');
      if Field is TSFFloat then
        CheckNear(0.5 / LightAtlasTileSize, TSFFloat(Field).Value, 'the inset: half a texel of a tile');
      Check(Pos('PLUG_light_color_scale', (Effect.FdParts[0] as TEffectPartNode).Contents) > 0,
        'the shared code colors the light by its tile');

      Field := A.Field('d3_light_tile_');
      Check((Field is TSFVec4f) and TVector4.PerfectlyEquals(TSFVec4f(Field).Value, TVector4.Zero),
        'a light starts without a tile');
      Check(SetLightTile(A, Round_), 'SetLightTile');
      Check(TVector4.PerfectlyEquals(TSFVec4f(A.Field('d3_light_tile_')).Value, Round_),
        'the light''s tile field');

      { the falloff image's tile }
      Check(Pos('d3_light_ftile_', (Effect.FdParts[0] as TEffectPartNode).Contents) > 0,
        'the shared code has the falloff tile');
      Check(SetLightFalloffTile(A, Square), 'SetLightFalloffTile');
      Check(TVector4.PerfectlyEquals(TSFVec4f(A.Field('d3_light_ftile_')).Value, Square),
        'the light''s falloff tile field');

      { the light stage's texture matrix: identity, then a stage's scroll
        and rotate (CGE's v = 1 - t), and zeroClamp in the third row }
      Field := A.Field('d3_light_texm_');
      Check((Field is TSFMatrix3f) and TMatrix3.PerfectlyEquals(TSFMatrix3f(Field).Value, TMatrix3.Identity),
        'a light starts with an identity texture matrix');
      Mat := Decls.ParseMaterial('test/inline_light_rotate',
        '{' + LineEnding + 'map lights/round.tga' + LineEnding + 'colored' + LineEnding +
        'scroll 0.25, 0.5' + LineEnding + 'zeroClamp' + LineEnding + '}');
      try
        Check(Mat.StageZeroClamp, 'zeroClamp on the light stage');
        Ctx := DefaultExprContext;
        Check(SetLightTexMatrix(A, TD3Material.TexMatrix(Mat.StageTexOps, Ctx), Mat.StageZeroClamp),
          'SetLightTexMatrix');
        T := TSFMatrix3f(A.Field('d3_light_texm_')).Value;
        CheckNear(0.25, T.Data[2, 0], 'the scroll moves s');
        CheckNear(-0.5, T.Data[2, 1], 'the scroll moves CGE''s v the other way');
        CheckNear(2, T.Data[2, 2], 'zeroClamp is a 2 in the third row');
      finally
        Mat.Free;
      end;
      Mat := Decls.ParseMaterial('test/inline_light_plain', '{ map lights/round.tga colored }');
      try
        Check(not Mat.StageZeroClamp, 'no zeroClamp without the keyword');
        Check(Mat.SecondLightStage = nil, 'one light stage: no second');
        CheckEquals(1, Mat.LightStageCount, 'one light stage');
      finally
        Mat.Free;
      end;

      { a second stage with the same image (lights/rotate, the door lock
        lamps' red and green stages): its condition and zeroClamp }
      Mat := Decls.ParseMaterial('test/inline_light_two',
        '{ map lights/round.tga' + LineEnding + 'colored' + LineEnding + 'rotate time' + LineEnding + '}' + LineEnding +
        '{ if ( parm7 != 0 )' + LineEnding + 'map lights/round.tga' + LineEnding + 'rgb 0.5' + LineEnding +
        'scroll 0.25, 0' + LineEnding + 'zeroClamp' + LineEnding + '}');
      try
        CheckEquals(1, Length(Mat.ExtraStages), 'the repeated image''s stage kept');
        CheckEquals(1, Mat.OverlayCount, 'the repeated image''s stage is drawn on surfaces');
        CheckEquals(2, Mat.LightStageCount, 'two light stages');
        Check(Mat.SecondLightStage <> nil, 'the second light stage');
        if Mat.SecondLightStage <> nil then
        begin
          Check(Mat.SecondLightStage^.ZeroClamp, 'the second stage''s zeroClamp');
          Check(not Mat.StageZeroClamp, 'the first stage has none');
          Check(Mat.SecondLightStage^.Condition <> nil, 'the second stage''s condition');
          Ctx := DefaultExprContext;
          CheckNear(0, Mat.SecondLightStage^.Condition.Eval(Ctx), 'parm7 0: the second stage is off');
          CheckNear(0.5, TD3Material.EvalExtraStageColor(Mat.SecondLightStage^, Ctx).X, 'its color');
          CheckNear(0.25, TD3Material.TexMatrix(Mat.SecondLightStage^.TexOps, Ctx).Data[3, 0], 'its own scroll');
        end;
      finally
        Mat.Free;
      end;

      { the second stage's fields and code }
      Check(Pos('d3_light_tile2_', (Effect.FdParts[0] as TEffectPartNode).Contents) > 0,
        'the shared code has the second stage''s tile');
      Check(TSFVec4f(A.Field('d3_light_tile2_')).Value.Z = 0, 'no second stage at first');
      Check(SetLightStage2(A, Square, TMatrix4.Identity, True), 'SetLightStage2');
      Check(TVector4.PerfectlyEquals(TSFVec4f(A.Field('d3_light_tile2_')).Value, Square),
        'the second stage''s tile field');
      CheckNear(2, TSFMatrix3f(A.Field('d3_light_texm2_')).Value.Data[2, 2], 'the second stage''s zeroClamp');
      Check(SetLightStageWeights(A, Vector3(0.25, 1, 0), Vector3(0.75, 0, 1)), 'SetLightStageWeights');
      CheckNear(0.75, TSFVec3f(A.Field('d3_light_w2_')).Value.X, 'the second stage''s share');

      { the other lights share the effect }
      SetLightVolume(B, Shared, 1, M, Profile);
      Check(A.FdEffects[0] = B.FdEffects[0], 'lights with tiles share their effect');
    finally
      FreeAndNil(A);
      FreeAndNil(B);
    end;
  finally
    { the next tests' lights: no atlas }
    LightImages := False;
    LightAtlasClear;
    LightImages := True;
  end;
end;

procedure TestLightVolumes;
var
  M: TMatrix4;
  Origin: TVector3;
  Profile, Round_, Square: TD3LightProfile;
begin
  { a point light box 100 x 200 x 50 around (10, 20, 30) }
  Origin := Vector3(10, 20, 30);
  M := PointLightMatrix(Origin, TMatrix3.Identity, Vector3(100, 200, 50));
  CheckVec(Vector3(0.5, 0.5, 0.5), LightTexCoord(M, D3ToCge(Origin)), 'point light center');
  CheckVec(Vector3(1, 0.5, 0.5), LightTexCoord(M, D3ToCge(Origin + Vector3(100, 0, 0))), 'point light +X edge');
  CheckVec(Vector3(0.5, 0, 0.5), LightTexCoord(M, D3ToCge(Origin + Vector3(0, -200, 0))), 'point light -Y edge');
  CheckVec(Vector3(0.5, 0.5, 1), LightTexCoord(M, D3ToCge(Origin + Vector3(0, 0, 50))), 'point light top (falloff 1)');
  { rotated 90 degrees: the box's X axis is the world's Y }
  M := PointLightMatrix(Origin, YawMatrix(90), Vector3(100, 200, 50));
  CheckVec(Vector3(1, 0.5, 0.5), LightTexCoord(M, D3ToCge(Origin + Vector3(0, 100, 0))), 'rotated point light');

  { a projected light pointing down 190 units, 90 half width / height }
  Origin := Vector3(0, -150, 190);
  M := ProjectedLightMatrix(Origin, TMatrix3.Identity, Vector3(0, 0, -190), Vector3(0, 90, 0),
    Vector3(90, 0, 0), TVector3.Zero, TVector3.Zero, False);
  CheckVec(Vector3(0.5, 0.5, 1), LightTexCoord(M, D3ToCge(Vector3(0, -150, 0))), 'projected light target');
  CheckVec(Vector3(1, 0.5, 1), LightTexCoord(M, D3ToCge(Vector3(90, -150, 0))), 'projected light right edge');
  CheckVec(Vector3(0.5, 1, 1), LightTexCoord(M, D3ToCge(Vector3(0, -60, 0))), 'projected light up edge');
  { half way down the frustum is half as wide }
  CheckVec(Vector3(1, 0.5, 0.5), LightTexCoord(M, D3ToCge(Vector3(45, -150, 95))), 'projected light perspective');
  Check(LightTexCoord(M, D3ToCge(Vector3(0, -150, 300))).X < 0, 'behind a projected light: w <= 0');
  { light_start / light_end set the falloff range }
  M := ProjectedLightMatrix(Origin, TMatrix3.Identity, Vector3(0, 0, -190), Vector3(0, 90, 0),
    Vector3(90, 0, 0), Vector3(0, 0, -10), Vector3(0, 0, -210), True);
  CheckNear(0.9, LightTexCoord(M, D3ToCge(Vector3(0, -150, 0))).Z, 'projected falloff from start to end');
  { light strength at a point (picks the shadow casting light) }
  M := PointLightMatrix(Vector3(0, 0, 0), TMatrix3.Identity, Vector3(100, 100, 100));
  Profile := LightProfile('', '', False);
  CheckNear(1, LightVolumeStrength(M, Profile, D3ToCge(Vector3(0, 0, 0))), 'strength at the light center');
  Check(LightVolumeStrength(M, Profile, D3ToCge(Vector3(50, 0, 0))) < 1, 'strength fades');
  CheckNear(0, LightVolumeStrength(M, Profile, D3ToCge(Vector3(150, 0, 0))), 'no strength outside the box');
  { profiles measured from the test PK4's images (tools/make_test_pk4.py):
    round.tga is 1 up to 0.75 of its radius, then fades to 0; squarelight1
    fades in its outer quarter, squarely }
  Round_ := LightProfile('lights/round.tga', '_noFalloff', True);
  CheckNear(1, Round_.Projection[0], 'round: 1 at the center', 0.02);
  CheckNear(1, Round_.Projection[5], 'round: 1 at 0.625', 0.02);
  Check(Round_.Projection[8] < 0.1, 'round: dark at the edge');
  Check((Round_.Norm >= 1.5) and (Round_.Norm <= 3), 'round: a round norm');
  CheckNear(1, Round_.Falloff[0], 'noFalloff: 1 at the start');
  CheckNear(1, Round_.Falloff[8], 'noFalloff: 1 at the end');
  Square := LightProfile('lights/squarelight1.tga', 'makeintensity(lights/squarelight1a.tga)', False);
  Check(Square.Norm > 6, 'squarelight1: a square norm');
  CheckNear(1, Square.Projection[4], 'squarelight1: 1 at half its size', 0.02);
  CheckNear(1, Square.Falloff[4], 'squarelight1a: 1 in the middle', 0.05);
  Check(Square.Falloff[0] < 0.1, 'squarelight1a: dark at the start');
  Check(Square.Falloff[8] < 0.1, 'squarelight1a: dark at the end');
  CheckNear((Square.Falloff[2] + Square.Falloff[3]) / 2, ProfileAt(Square.Falloff, 2.5 / 8),
    'ProfileAt interpolates between samples');
  { a strength with a square profile is the same along the axis and the diagonal }
  CheckNear(LightVolumeStrength(M, Square, D3ToCge(Vector3(40, 0, 0))),
    LightVolumeStrength(M, Square, D3ToCge(Vector3(40, 40, 0))), 'square profile: corner like the axis', 0.02);
  { analytic projection shapes from image names }
  Check(ProjectionShape('lights/squarelight1.tga') = lsSquare, 'squarelight1 is a square');
  Check(ProjectionShape('makeintensity(lights/round.tga)') = lsRound, 'round is a disc');
  Check(ProjectionShape('') = lsRound, 'default projection is a disc');
  Check(ProjectionShape('lights/bright.tga') = lsFull, 'bright fills the volume');
  CheckEquals('lights/window.tga', Decls.Material('lights/test_window').StageImage, 'light shader projection image');
  CheckEquals('lights/projfalloff.tga', Decls.Material('lights/test_window').LightFalloffImage, 'light shader falloff image');
end;

function TexApply(const M: TMatrix4; const S, V: Single): TVector2;
var
  R: TVector4;
begin
  R := M * Vector4(S, V, 0, 1);
  Result := Vector2(R.X, R.Y);
end;

function MakeOps(const Kinds: array of TD3TexOpKind; const Args: array of String): TD3TexOps;
var
  I: Integer;
begin
  SetLength(Result, Length(Kinds));
  for I := 0 to High(Kinds) do
  begin
    Result[I].Kind := Kinds[I];
    Result[I].A := ParseD3ExpressionString(Args[I * 2], @Decls.Table);
    if Args[I * 2 + 1] <> '' then
      Result[I].B := ParseD3ExpressionString(Args[I * 2 + 1], @Decls.Table)
    else
      Result[I].B := nil;
  end;
end;

procedure FreeOps(var Ops: TD3TexOps);
var
  I: Integer;
begin
  for I := 0 to High(Ops) do
  begin
    Ops[I].A.Free;
    Ops[I].B.Free;
  end;
  Ops := nil;
end;

procedure CheckVec2(const Expected, Actual: TVector2; const What: String);
begin
  Check(TVector2.Equals(Expected, Actual, 0.001),
    Format('%s: expected %s, got %s', [What, Expected.ToString, Actual.ToString]));
end;

procedure TestMaterialStages;
var
  Ops: TD3TexOps;
  Ctx: TD3ExprContext;
  M: TD3Material;
  App: TAppearanceNode;
  Proc: TD3ProcFile;
  Root: TX3DRootNode;
  Sprites: Integer;
begin
  Ctx := DefaultExprContext;
  Ctx.Time := 2;
  { scroll s: plain shift }
  Ops := MakeOps([toScroll], ['time * 0.125', '0']);
  CheckVec2(Vector2(0.35, 0.4), TexApply(TD3Material.TexMatrix(Ops, Ctx), 0.1, 0.4), 'scroll s');
  Check(TD3Material.TexOpsAnimated(Ops), 'scroll by time is animated');
  FreeOps(Ops);
  { scroll t: Doom 3's t goes down the image, CGE's v up }
  Ops := MakeOps([toScroll], ['0', '0.25']);
  CheckVec2(Vector2(0.1, 0.15), TexApply(TD3Material.TexMatrix(Ops, Ctx), 0.1, 0.4), 'scroll t moves v down');
  Check(not TD3Material.TexOpsAnimated(Ops), 'constant scroll');
  FreeOps(Ops);
  { scale 2: Doom (s, t) -> (2s, 2t); in CGE v = 1 - t }
  Ops := MakeOps([toScale], ['2', '2']);
  CheckVec2(Vector2(0.2, 0.6), TexApply(TD3Material.TexMatrix(Ops, Ctx), 0.1, 0.8), 'scale');
  FreeOps(Ops);
  { centerScale keeps the center }
  Ops := MakeOps([toCenterScale], ['3', '3']);
  CheckVec2(Vector2(0.5, 0.5), TexApply(TD3Material.TexMatrix(Ops, Ctx), 0.5, 0.5), 'centerScale center');
  FreeOps(Ops);
  { rotate a quarter cycle around the center }
  Ops := MakeOps([toRotate], ['0.25', '']);
  CheckVec2(Vector2(0.5, 0.5), TexApply(TD3Material.TexMatrix(Ops, Ctx), 0.5, 0.5), 'rotate center');
  CheckVec2(Vector2(0.5, 0), TexApply(TD3Material.TexMatrix(Ops, Ctx), 1, 0.5), 'rotate quarter');
  FreeOps(Ops);
  { order (idMaterial::MultiplyTextureMatrix, matrix = old * new): the
    later keyword applies to the coordinates first. scale then scroll:
    (s + 0.5) * 2 }
  Ops := MakeOps([toScale, toScroll], ['2', '1', '0.5', '0']);
  CheckVec2(Vector2(1.2, 0.4), TexApply(TD3Material.TexMatrix(Ops, Ctx), 0.1, 0.4), 'keywords compose in order');
  FreeOps(Ops);
  { scroll then scale (hell's lava): 2s + 0.5, the scroll not scaled }
  Ops := MakeOps([toScroll, toScale], ['0.5', '0', '2', '1']);
  CheckVec2(Vector2(0.7, 0.4), TexApply(TD3Material.TexMatrix(Ops, Ctx), 0.1, 0.4), 'scroll then scale');
  FreeOps(Ops);

  M := Decls.Material('textures/test/screen');
  CheckEquals(2, Length(M.StageTexOps), 'screen: scroll and scale');
  Check(TD3Material.TexOpsAnimated(M.StageTexOps), 'screen scrolls with time');
  Check(M.StageTexOps[0].Kind = toScroll, 'screen first keyword');
  M := Decls.Material('textures/test/lightpanel');
  Check(M.StageColorAnimated, 'light panels pulse');
  Check(Length(M.StageTexOps) = 0, 'light panels have no texture matrix');
  M := Decls.Material('textures/test/sky');
  CheckEquals('env/testsky', M.SkyCubeMap, 'sky cube map');
  Check(M.SkyCameraCubeMap, 'cameraCubeMap');
  Check(M.IsInvisible, 'sky surfaces are not drawn');
  CheckEquals('env/testsky_forward.tga', FindImageFile('env/testsky_forward'), 'sky image');

  { more stages }
  M := Decls.Material('textures/test/door');
  CheckEquals('textures/test/metal_d.tga', M.DiffuseImage, 'door is lit');
  CheckEquals('textures/test/doorlights.tga', M.StageImage, 'door glow stage');
  CheckEquals(1, M.OverlayCount, 'door: the glow is an overlay');
  Check(M.StageColorAnimated, 'door glow pulses');
  App := OverlayAppearance('textures/test/door', 0);
  try
    Check(App.Material is TUnlitMaterialNode, 'overlay is unlit');
    Check((App.BlendMode <> nil) and (App.BlendMode.DestFactor = bdOne), 'overlay blends additively');
    Check(not App.ShadowCaster, 'overlay casts no shadow');
  finally
    FreeIfUnusedAndNil(App);
  end;

  M := Decls.ParseMaterial('test/inline_stages',
    '{ blend add map a.tga }' + LineEnding + '{ blend filter map b.tga' + LineEnding + 'rgb 0.5' + LineEnding +
      '}' + LineEnding + '{ blend diffusemap map c.tga }');
  try
    CheckEquals('a.tga', M.StageImage, 'first plain stage');
    CheckEquals(1, Length(M.ExtraStages), 'second plain stage kept');
    if Length(M.ExtraStages) = 1 then
    begin
      CheckEquals('b.tga', M.ExtraStages[0].Image, 'extra stage image');
      Check(M.ExtraStages[0].Blend = bmFilter, 'extra stage blend');
      Check(M.ExtraStages[0].ColorExpr[0] <> nil, 'extra stage color');
    end;
    CheckEquals('c.tga', M.DiffuseImage, 'diffuse stage after the plain ones');
    CheckEquals(2, M.OverlayCount, 'lit material: both plain stages are overlays');
  finally
    M.Free;
  end;

  { a gl_dst_alpha stage after a maskcolor stage: its own image (scrolled)
    weighed by the mask's alpha (the lost soul's lostfx) }
  M := Decls.ParseMaterial('test/inline_mask',
    '{ maskcolor map makealpha(m.tga) }' + LineEnding +
    '{ blend gl_dst_alpha, gl_one maskalpha map f.tga translate time * 0.2 , time * 1.1 }');
  try
    CheckEquals('f.tga', M.StageImage, 'masked stage: its own image');
    CheckEquals('makealpha(m.tga)', M.StageMaskImage, 'masked stage: the mask');
    Check(M.StageBlend = bmAddAlpha, 'masked stage: added by its alpha');
    CheckEquals(1, Length(M.StageTexOps), 'masked stage keeps its scroll');
  finally
    M.Free;
  end;

  M := Decls.Material('textures/test/glass');
  Check(M.DrawAsGlass, 'glass: only a reflection stage');
  CheckEquals('', M.SkyCubeMap, 'a reflected cube map is not a sky');
  CheckEquals('env/testenv', M.ReflectCubeMap, 'glass reflects a cube map');
  CheckEquals('', M.HazeNormalMap, 'glass: no heat haze');
  M := Decls.Material('textures/test/hazeglass');
  Check(M.DrawAsGlass, 'heat haze: only a program stage');
  CheckEquals('textures/test/haze_local.tga', M.HazeNormalMap, 'heat haze normal map (fragmentMap 1)');
  CheckEquals('', M.HazeMask, 'heatHaze.vfp has no mask');
  Check((M.HazeScroll[0] <> nil) and M.HazeScroll[0].UsesTime, 'heat haze scroll (vertexParm 0) uses time');
  Check(Abs(M.HazeMagnitude - 1.5) < 0.001, 'heat haze magnitude (vertexParm 1)');
  CheckEquals('', M.ReflectCubeMap, 'heat haze: no reflection');
  M := Decls.Material('textures/test/shinymetal');
  Check(not M.DrawAsGlass, 'shiny metal is lit');
  CheckEquals('textures/test/metal_d.tga', M.DiffuseImage, 'shiny metal diffuse map');
  CheckEquals('env/testenv', M.ReflectCubeMap, 'shiny metal reflects a cube map');
  Check(M.ReflectColorExpr[0] <> nil, 'reflection color (rgb)');
  M := Decls.Material('textures/test/flare');
  CheckEquals('sprite', M.Deform, 'deform sprite');
  Check(not M.DrawAsGlass, 'flare is drawn normally');

  Proc := TD3ProcFile.Create;
  Root := TX3DRootNode.Create;
  try
    Proc.LoadFromVfs('maps/testmap.proc');
    TDoom3Map.BuildProcModel(Proc.FindModel('door_1'), Root, Root);
    CheckEquals(3, Root.FdChildren.Count, 'door: metal, door and its overlay shapes');
    Root.FdChildren.Clear;
    Sprites := SpriteCount;
    TDoom3Map.BuildProcModel(Proc.Model(0), Root, Root);
    CheckEquals(1, SpriteCount - Sprites, 'one flare billboard in room A');
  finally
    Root.Free;
    Proc.Free;
  end;
end;

function PixelAt(const Img: TCastleImage; const X, Y: Integer): TVector4;
begin
  { GUI coordinates (640 x 480, y goes down) on the GuiImageWidth x
    GuiImageHeight image }
  Result := Img.Colors[Trunc((X + 0.5) * Img.Width / GuiWidth),
    Img.Height - 1 - Trunc((Y + 0.5) * Img.Height / GuiHeight), 0];
end;

function BrightPixels(const Img: TCastleImage; const X0, Y0, X1, Y1: Integer): Integer;
var
  X, Y: Integer;
  C: TVector4;
begin
  Result := 0;
  for Y := Y0 to Y1 do
    for X := X0 to X1 do
    begin
      C := PixelAt(Img, X, Y);
      if C.X + C.Y + C.Z > 2.4 then
        Inc(Result);
    end;
end;

{ Pixels with some light (anti-aliased text's thin strokes too). }
function LitPixels(const Img: TCastleImage; const X0, Y0, X1, Y1: Integer): Integer;
var
  X, Y: Integer;
  C: TVector4;
begin
  Result := 0;
  for Y := Y0 to Y1 do
    for X := X0 to X1 do
    begin
      C := PixelAt(Img, X, Y);
      if C.X + C.Y + C.Z > 1.2 then
        Inc(Result);
    end;
end;

procedure TestGuis;
var
  Gui: TD3Gui;
  W: TD3GuiWindow;
  State: TStringList;
  Img: TRGBAlphaImage;
  C: TVector4;
  Url1, Url2: String;
begin
  CheckEquals('guis/a.gui', GuiSurfPath('entity', 'guis/a.gui', 'guis/b.gui', ''), 'guisurf entity');
  CheckEquals('guis/b.gui', GuiSurfPath('entity2', 'guis/a.gui', 'guis/b.gui', ''), 'guisurf entity2');
  CheckEquals('guis/x.gui', GuiSurfPath('guis/x.gui', 'guis/a.gui', '', ''), 'guisurf path');
  Check(Decls.Material('textures/test/guiscreen').GuiSurf = 'entity', 'guisurf material');

  Gui := TD3Gui.Create;
  State := TStringList.Create;
  try
    Check(Gui.LoadFromVfs('guis/test_panel.gui'), 'load test_panel.gui');
    CheckEquals(8, Gui.WindowCount, 'panel windows (definevec4 and events are not windows)');
    W := Gui.FindWindow('header');
    Check(W <> nil, 'find header window');
    if W <> nil then
    begin
      CheckNear(110, W.Rect.Height, 'header rect height');
      CheckNear(0.55, W.BackColor.X, 'header backcolor');
      CheckEquals('gui::gui_parm1', W.Text, 'header text');
      CheckEquals(1, W.TextAlign, 'header textalign');
    end;
    W := Gui.FindWindow('hidden');
    Check((W <> nil) and not W.Visible, 'visible 0');
    W := Gui.FindWindow('body');
    Check((W <> nil) and (W.BorderSize = 3), 'bordersize');

    State.Values['gui_parm1'] := 'AREA A';
    State.Values['gui_parm2'] := 'Hello';
    Img := RenderGui(Gui, State);
    try
      CheckEquals(GuiImageWidth, Img.Width, 'GUI image width (a power of two)');
      C := PixelAt(Img, 5, 5);
      Check((C.X > 0.4) and (C.Y < 0.2), Format('header is red, got %s', [C.ToString]));
      Check(BrightPixels(Img, 200, 10, 440, 100) > 50, 'header text drawn (gui::gui_parm1)');
      C := PixelAt(Img, 100, 420);
      Check(C.X < 0.5, Format('the hidden red window is not drawn, got %s', [C.ToString]));
      C := PixelAt(Img, 31, 300);
      Check(C.Z > 0.4, 'body border drawn');
    finally
      Img.Free;
    end;
    { an empty state: the header has no text }
    State.Clear;
    Img := RenderGui(Gui, State);
    try
      Check(BrightPixels(Img, 200, 10, 440, 100) < 5, 'empty gui:: text');
    finally
      Img.Free;
    end;

    Check(Gui.LoadFromVfs('guis/test_status.gui'), 'load test_status.gui');
    CheckEquals(6, Gui.WindowCount, 'status windows (one-line windowDefs)');
    Img := RenderGui(Gui, nil);
    try
      C := PixelAt(Img, 100, 170);
      Check((C.Y > 0.6) and (C.X < 0.4), Format('green bar, got %s', [C.ToString]));
      C := PixelAt(Img, 100, 310);
      Check((C.X > 0.7) and (C.Y < 0.4), 'red bar');
    finally
      Img.Free;
    end;
  finally
    State.Free;
    Gui.Free;
  end;

  State := TStringList.Create;
  try
    State.Values['gui_parm1'] := 'X';
    Url1 := GuiImageUrl('guis/test_panel.gui', State);
    Url2 := GuiImageUrl('GUIS/test_panel.gui', State);
    Check((Url1 <> '') and (Url1 = Url2), 'GUI images are cached per path and state');
    State.Values['gui_parm1'] := 'Y';
    Check(GuiImageUrl('guis/test_panel.gui', State) <> Url1, 'another state, another image');
    CheckEquals('', GuiImageUrl('guis/missing.gui', nil), 'missing GUI');
  finally
    State.Free;
  end;
end;

{ Is the polyhedron closed: every directed edge has its reverse in
  another face (what CGE's shadow volumes need)? }
function PolyhedronClosed(const P: TD3Polyhedron): Boolean;
var
  F, K, F2, K2: Integer;
  A, B: TVector3;
  Found: Boolean;
begin
  for F := 0 to High(P) do
    for K := 0 to High(P[F]) do
    begin
      A := P[F][K];
      B := P[F][(K + 1) mod Length(P[F])];
      Found := False;
      for F2 := 0 to High(P) do
        if F2 <> F then
          for K2 := 0 to High(P[F2]) do
            if TVector3.PerfectlyEquals(P[F2][K2], B) and
               TVector3.PerfectlyEquals(P[F2][(K2 + 1) mod Length(P[F2])], A) then
              Found := True;
      if not Found then
        Exit(False);
    end;
  Result := True;
end;

{ Several lights casting shadow volumes (r_shadowLights, CGE change A):
  the strongest lights at the player, flags on exactly them. }
{ The debug views' lines (Doom3DebugDraw: r_showLights, g_showTriggers,
  g_showCollisionWorld, g_showCollisionModels). }
procedure TestDebugDraw;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Lines: TD3DebugLines;
  Draw: TD3DebugDraw;
  C: array [0..7] of TVector3;
  I, N, Lights, Cyan: Integer;
  L: TD3LightInfo;
  P: TVector3;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  Lines := TD3DebugLines.Create;
  Draw := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for the debug views');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    P := D3ToCge(Vector3(-160, -160, 40));
    Map.UpdateShadowLight(P);

    { a point light's volume is centered on it, as wide as its radius }
    I := Map.FindLight('light_1');
    Check(I >= 0, 'light_1 for the debug views');
    if I >= 0 then
    begin
      L := Map.Light(I);
      Check(not L.Projected, 'light_1 is a point light');
      Check(LightVolumeCorners(L, C), 'light_1 volume corners');
      Check(PointsDistance((C[0] + C[7]) * 0.5, L.Location) < 1, 'light_1 volume centered on the light');
      Check(Abs(PointsDistance(C[0], C[7]) - PointsDistance(L.VolumeMin, L.VolumeMax)) < 2,
        Format('light_1 volume diagonal (%.1f, its box %.1f)',
          [PointsDistance(C[0], C[7]), PointsDistance(L.VolumeMin, L.VolumeMax)]));
    end;

    Lights := DebugLightVolumes(Lines, Map, True);
    CheckEquals(Map.LightCount, Lights, 'every light''s volume drawn with r_showLights 2');
    { 12 edges each, and a line to each shadow light's origin }
    CheckEquals(12 * Lights + Length(Map.ShadowLights), Lines.SegmentCount, 'light volume segments');
    CheckEquals(12 * Length(Map.ShadowLights) + Length(Map.ShadowLights), Lines.Points[True].Count div 2,
      'the shadow lights thick');

    Lines.Clear;
    N := DebugTriggers(Lines, Game);
    CheckEquals(Game.Triggers.Count, N, 'every trigger volume drawn');
    Check(Lines.SegmentCount >= 12 * N, 'trigger volume segments');

    if Map.Collision <> nil then
    begin
      Lines.Clear;
      { near the playerclip wall (y = 0 for x < -120) }
      N := DebugCollisionWorld(Lines, Map, D3ToCge(Vector3(-200, -60, 40)), 200);
      Check(N > 0, 'collision polygons near the start');
      Cyan := 0;
      for I := 0 to Lines.Colors[False].Count - 1 do
        if TVector3.Equals(Lines.Colors[False][I], Vector3(0.2, 1, 1)) then
          Inc(Cyan);
      Check(Cyan > 0, 'the playerclip wall (the test textures/common/clip: playerclip only) drawn in cyan');
      Lines.Clear;
      CheckEquals(0, DebugCollisionWorld(Lines, Map, Vector3(100000, 100000, 100000), 200),
        'no collision polygons far away');
    end;

    Lines.Clear;
    N := DebugBodies(Lines, Map, Game, P, P - Vector3(0, 68, 0), 74, 768);
    Check(N >= 1, 'the player''s box at least');

    Draw := TD3DebugDraw.Create(nil);
    Check(not Draw.Active, 'debug views off by default');
    Draw.Update(Map, Game, P, P - Vector3(0, 68, 0), 74);
    Check(not Draw.Scene.Exists, 'no lines while off');
    Draw.ShowLights := 1;
    Draw.ShowTriggers := True;
    Draw.Update(Map, Game, P, P - Vector3(0, 68, 0), 74);
    Check(Draw.Scene.Exists, 'lines shown');
    Check(Pos('triggers ' + IntToStr(Game.Triggers.Count), Draw.Summary) > 0, 'summary: ' + Draw.Summary);
  finally
    FreeAndNil(Draw);
    FreeAndNil(Lines);
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestShadowLights;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  P: TVector3;
  I, J, Casting, Volumes: Integer;
  InList: Boolean;
  Prelight: TCastleScene;

  { lights/test_stages: 3 stages picked by parm7, the first two that are
    on drawn (Slot1, Slot2) with their tiles }
  procedure TestStageSlots;
  var
    L: Integer;
    Mat: TD3Material;
    Ctx: TD3ExprContext;
    Info: TD3LightInfo;
  begin
    Mat := Decls.Material('lights/test_stages');
    CheckEquals(3, Mat.LightStageCount, 'test_stages: 3 light stages');
    CheckEquals(2, Length(Mat.ExtraStages), 'test_stages: two later stages');
    { the order is the material's: the one repeating the first image first }
    CheckEquals(LowerCase(Mat.StageImage), LowerCase(Mat.LightStageImage(1)), 'stage 1 repeats the first image');
    Check(Mat.LightStage(2) = @Mat.ExtraStages[1], 'stage 2 is the last one');
    CheckEquals('lights/squarelight1.tga', LowerCase(Mat.LightStageImage(2)), 'stage 2''s image');
    Check(Mat.LightStageZeroClamp(1) and not Mat.LightStageZeroClamp(2), 'the stages'' zeroClamp');
    Ctx := DefaultExprContext;
    Check(Mat.LightStageOn(0, Ctx) and not Mat.LightStageOn(1, Ctx) and not Mat.LightStageOn(2, Ctx),
      'parm7 0: only the first stage is on');
    Ctx.Parms[7] := 1;
    Check(not Mat.LightStageOn(0, Ctx) and Mat.LightStageOn(1, Ctx) and Mat.LightStageOn(2, Ctx),
      'parm7 1: the second and third');
    CheckNear(0.5, Mat.EvalLightStageColor(1, Ctx).X, 'stage 1''s color');
    Check(Mat.LightStageAnimated(1) = False, 'a rotation isn''t a color animation');
    Check(TD3Material.TexOpsAnimated(Mat.LightStageTexOps(1)), 'stage 1 turns');

    L := Map.FindLight('light_trig');
    Check(L >= 0, 'light_trig for the stage slots');
    if L < 0 then
      Exit;
    Map.SetLightParm(L, 7, 0);
    Map.SetLightShader(L, 'lights/test_stages');
    Info := Map.Light(L);
    CheckEquals(3, Length(Info.StageTiles), 'a tile per stage');
    Check((Info.StageTiles[0].Z > 0) and (Info.StageTiles[2].Z > 0), 'the stages'' images are in the atlas');
    Check(TVector4.PerfectlyEquals(Info.StageTiles[0], Info.StageTiles[1]), 'the repeat stage shares the tile');
    CheckEquals(0, Info.Slot1, 'parm7 0: slot 1 is the first stage');
    CheckEquals(-1, Info.Slot2, 'parm7 0: no second slot');
    Check(TVector4.PerfectlyEquals(Info.Tile, Info.StageTiles[0]), 'parm7 0: the first stage''s tile');
    Check(Info.Tile2.Z = 0, 'parm7 0: no second tile');
    Map.SetLightParm(L, 7, 1);
    Info := Map.Light(L);
    CheckEquals(1, Info.Slot1, 'parm7 1: slot 1 is the second stage');
    CheckEquals(2, Info.Slot2, 'parm7 1: slot 2 is the third stage');
    Check(TVector4.PerfectlyEquals(Info.Tile2, Info.StageTiles[2]), 'parm7 1: the third stage''s tile');
    Check(TVector4.PerfectlyEquals(TSFVec4f(Info.Node.Field('d3_light_tile2_')).Value, Info.StageTiles[2]),
      'parm7 1: the node''s second tile');
    CheckNear(2, TSFMatrix3f(Info.Node.Field('d3_light_texm_')).Value.Data[2, 2],
      'parm7 1: the first slot''s zeroClamp');
    Map.SetLightParm(L, 7, 2);
    Info := Map.Light(L);
    CheckEquals(2, Info.Slot1, 'parm7 2: slot 1 is the third stage');
    CheckEquals(-1, Info.Slot2, 'parm7 2: no second slot');
    Check(TVector4.PerfectlyEquals(TSFVec4f(Info.Node.Field('d3_light_tile_')).Value, Info.StageTiles[2]),
      'parm7 2: the node''s tile is the third stage''s');
    Check(TSFVec4f(Info.Node.Field('d3_light_tile2_')).Value.Z = 0, 'parm7 2: the node has no second tile');
    Map.SetLightParm(L, 7, 0);
    Info := Map.Light(L);
    CheckEquals(0, Info.Slot1, 'parm7 0 again: the first stage');
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for shadow lights');
    P := D3ToCge(Vector3(-160, -160, 40));
    CheckEquals(8, Map.ShadowLightsMax, 'eight shadow lights by default');
    Map.ShadowLightsMax := 1;
    Map.UpdateShadowLight(P);
    CheckEquals(1, Length(Map.ShadowLights), 'one shadow light');
    Check(Map.ShadowLight >= 0, 'a shadow light at the start');
    if Map.ShadowLight >= 0 then
      CheckEquals('light_1', Map.Light(Map.ShadowLight).Entity.Name, 'room A''s main light casts');

    Map.ShadowLightsMax := 3;
    Map.UpdateShadowLight(P);
    CheckEquals(3, Length(Map.ShadowLights), 'three shadow lights');
    if Length(Map.ShadowLights) = 3 then
    begin
      CheckEquals(Map.ShadowLights[0], Map.ShadowLight, 'ShadowLight is the first');
      CheckEquals('light_1', Map.Light(Map.ShadowLights[0]).Entity.Name, 'the strongest at the player first');
      Check((Map.ShadowLights[0] <> Map.ShadowLights[1]) and
        (Map.ShadowLights[1] <> Map.ShadowLights[2]) and
        (Map.ShadowLights[0] <> Map.ShadowLights[2]), 'three different lights');
    end;
    Check(Map.LightNoSpecular('light_5'), 'light_5 has "nospecular"');
    Check(not Map.LightNoSpecular('light_1'), 'light_1 has highlights');
    Casting := 0;
    for I := 0 to Map.LightCount - 1 do
    begin
      InList := False;
      for J in Map.ShadowLights do
        if J = I then
          InList := True;
      if Map.Light(I).Node.ShadowVolumesMain then
        Inc(Casting);
      Check(Map.Light(I).Node.ShadowVolumesMain = InList,
        'shadowVolumesMain exactly on the shadow lights: ' + Map.Light(I).Entity.Name);
    end;
    CheckEquals(3, Casting, 'three lights with shadowVolumesMain');

    { The precomputed shadow volumes cast with several lights too, each
      for its light only (CGE change S, CastShadowVolumesLight). The test
      level has one, for light_1. }
    Prelight := Map.PrelightScene(Map.ShadowLights[0]);
    Check(Prelight <> nil, 'light_1 has a precomputed shadow volume');
    if Prelight <> nil then
    begin
      Check(Prelight.Exists, 'the precomputed volume casts with several shadow lights');
      Check(Prelight.CastShadowVolumesLight = Map.Light(Map.ShadowLights[0]).Node,
        'the precomputed volume casts for its light only');
      Check(Prelight.CastShadows, 'the precomputed volume is a caster');
    end;
    Volumes := 0;
    for I := 0 to Map.LightCount - 1 do
      if (Map.PrelightScene(I) <> nil) and Map.PrelightScene(I).Exists then
        Inc(Volumes);
    CheckEquals(1, Volumes, 'one precomputed volume exists (the other shadow lights have none)');

    { back to one }
    Map.ShadowLightsMax := 1;
    Map.UpdateShadowLight(P);
    CheckEquals(1, Length(Map.ShadowLights), 'back to one shadow light');
    Casting := 0;
    for I := 0 to Map.LightCount - 1 do
      if Map.Light(I).Node.ShadowVolumesMain then
        Inc(Casting);
    CheckEquals(1, Casting, 'one light with shadowVolumesMain again');
    if Prelight <> nil then
      Check(Prelight.Exists, 'the precomputed volume still casts for the single shadow light');

    { without shadow lights the volumes don't exist }
    Map.ShadowLightsMax := 3;
    Map.UpdateShadowLight(P);
    Map.Shadows := False;
    Map.UpdateShadowLight(P);
    CheckEquals(0, Length(Map.ShadowLights), 'no shadow lights without shadows');
    if Prelight <> nil then
      Check(not Prelight.Exists, 'the precomputed volume is hidden without shadow lights');
    Map.Shadows := True;
    TestStageSlots;
  finally
    FreeAndNil(World);
  end;
end;

procedure TestShadowCasters;
var
  Brush: TD3CmBrush;
  Poly: TD3Polyhedron;
  Cm: TD3CollisionFile;
  W: TD3CollisionModel;
  I, Solid: Integer;
  AllClosed: Boolean;
  CasterRoot: TX3DRootNode;
  N: TVector3;
  App: TAppearanceNode;
begin
  { a 100 x 50 x 20 box brush: outward planes n . p = dist }
  Brush.Planes := [Vector4(1, 0, 0, 100), Vector4(-1, 0, 0, 0), Vector4(0, 1, 0, 50),
    Vector4(0, -1, 0, 0), Vector4(0, 0, 1, 20), Vector4(0, 0, -1, 0)];
  Brush.Mins := Vector3(0, 0, 0);
  Brush.Maxs := Vector3(100, 50, 20);
  Brush.Contents := 'solid';
  Poly := BrushPolyhedron(Brush, 0);
  CheckEquals(6, Length(Poly), 'box brush faces');
  Check((Length(Poly) > 0) and (Length(Poly[0]) = 4), 'box faces are quads');
  Check(PolyhedronClosed(Poly), 'box brush polyhedron is closed (2-manifold)');
  if Length(Poly) > 0 then
  begin
    { the first face (+X) is counter-clockwise seen from outside }
    N := TVector3.CrossProduct(Poly[0][1] - Poly[0][0], Poly[0][2] - Poly[0][0]);
    Check(N.X > 0, 'faces are counter-clockwise from outside');
    CheckNear(100, Poly[0][0].X, '+X face position');
  end;
  Poly := BrushPolyhedron(Brush, 1);
  if Length(Poly) > 0 then
    CheckNear(99, Poly[0][0].X, 'inset moves faces inside');
  { a wedge (5 planes) }
  Brush.Planes := [Vector4(0, 0, -1, 0), Vector4(0, -1, 0, 0), Vector4(0, 1, 0, 64),
    Vector4(-1, 0, 0, 0), Vector4(0.7071, 0, 0.7071, 45.25)];
  Brush.Maxs := Vector3(64, 64, 64);
  Poly := BrushPolyhedron(Brush, 0);
  CheckEquals(5, Length(Poly), 'wedge faces');
  Check(PolyhedronClosed(Poly), 'wedge polyhedron is closed');

  Cm := TD3CollisionFile.Create;
  try
    Cm.LoadFromVfs('maps/testmap.cm');
    W := Cm.World;
    Solid := 0;
    AllClosed := True;
    for I := 0 to High(W.Brushes) do
      if W.BrushCastsShadows(I) then
      begin
        Inc(Solid);
        if not PolyhedronClosed(BrushPolyhedron(W.Brushes[I], 1)) then
          AllClosed := False;
      end;
    CheckEquals(20, Solid, 'solid brushes cast shadows, the playerclip brush not');
    Check(AllClosed, 'every test level brush makes a closed caster');
    { the casters are shadow-only: invisible shapes }
    CasterRoot := BuildShadowCasterNode(W.Brushes, 1);
    try
      Check(CasterRoot.FdChildren.Count > 0, 'shadow caster shapes built');
      Check(not (CasterRoot.FdChildren[0] as TShapeNode).Visible, 'shadow casters are not rendered');
    finally
      CasterRoot.Free;
    end;
  finally
    Cm.Free;
  end;

  App := MaterialAppearance('textures/test/lightpanel');
  try
    Check(not App.ShadowCaster, 'noshadows material does not cast');
  finally
    App.Free;
  end;
  App := MaterialAppearance('textures/test/floor');
  try
    Check(App.ShadowCaster, 'other materials cast');
  finally
    App.Free;
  end;
end;

procedure TestEntityRotation;
var
  T: TCastleTransform;
  P, Expected: TVector3;
begin
  T := TCastleTransform.Create(nil);
  try
    SetD3Rotation(T, YawMatrix(135));
    { a model's +X (its front) must point along the yaw }
    P := T.Transform.MultPoint(D3ToCge(Vector3(1, 0, 0)));
    Expected := D3ToCge(Vector3(Cos(DegToRad(135)), Sin(DegToRad(135)), 0));
    Check(TVector3.Equals(P, Expected, 0.001),
      Format('yaw 135 turns +X to %s, got %s', [Expected.ToString, P.ToString]));
    P := T.Transform.MultPoint(D3ToCge(Vector3(0, 0, 1)));
    Check(TVector3.Equals(P, D3ToCge(Vector3(0, 0, 1)), 0.001), 'yaw keeps up');
  finally
    T.Free;
  end;
end;

procedure TestStaticModels;
var
  M: TD3StaticModel;
  S: TD3StaticSurface;
begin
  CheckEquals('textures/test/metal', AseBitmapToMaterial('\\purgatory\doom\base\textures\test\metal.tga'),
    'ASE bitmap with a UNC path');
  CheckEquals('textures/test/lightpanel', AseBitmapToMaterial('C:\Doom3\BASE\Textures\test\lightpanel.tga'),
    'ASE bitmap with a drive path');
  CheckEquals('textures/a/b', AseBitmapToMaterial('D:\art\textures\a\b.tga'), 'ASE bitmap without base/');
  Check(IsStaticModelPath('models/x/y.LWO') and IsStaticModelPath('a.ase') and
    not IsStaticModelPath('a.md5mesh'), 'IsStaticModelPath');

  M := StaticModels.Model('models/mapobjects/test/barrel.lwo');
  Check(M <> nil, 'load barrel.lwo');
  if M <> nil then
  begin
    CheckEquals(2, M.Surfaces.Count, 'barrel surfaces (unused tag skipped)');
    S := FindSurface(M, 'models/mapobjects/test/barrel');
    Check(S <> nil, 'barrel side surface');
    if S <> nil then
    begin
      CheckEquals(32, S.TriangleCount, 'barrel sides: 16 quads');
      { the first quad faces +X (angle 0..22.5 degrees) }
      Check(FirstNormal(S).X > 0.9, 'barrel side faces out (clockwise in the file)');
      { the seam quad (the 16th) uses u = 1 from VMAD at its second column }
      CheckNear(1, S.TexCoords[15 * 4 + 1].X, 'VMAD overrides the seam UV');
      CheckNear(0, S.TexCoords[15 * 4].X - 15 / 16, 'VMAP UV of the seam quad first column');
      CheckNear(1, S.TexCoords[0].Y, 'top ring v = 1 (CGE v = LightWave v)');
    end;
    S := FindSurface(M, 'textures/test/metal');
    if S <> nil then
    begin
      CheckEquals(28, S.TriangleCount, 'barrel caps: two 16-gons as fans');
      Check(FirstNormal(S).Z > 0.9, 'barrel top cap faces up');
    end else
      Check(False, 'barrel cap surface');
    CheckNear(44, M.BoundsMax.Z, 'barrel height (LightWave y -> Doom 3 z)');
    CheckNear(18, M.BoundsMax.X, 'barrel radius', 0.05);
  end;

  M := StaticModels.Model('models/mapobjects/test/terminal.ase');
  Check(M <> nil, 'load terminal.ase');
  if M <> nil then
  begin
    CheckEquals(2, M.Surfaces.Count, 'terminal surfaces from sub-materials');
    S := FindSurface(M, 'textures/test/screen');
    if S <> nil then
    begin
      CheckEquals(2, S.TriangleCount, 'terminal screen triangles');
      Check(FirstNormal(S).X > 0.5, 'terminal screen faces +X');
      CheckNear(0, S.TexCoords[0].Y, 'ASE v kept (CGE convention)');
    end else
      Check(False, 'terminal screen surface (MESH_MTLID 1)');
    S := FindSurface(M, 'textures/test/metal');
    if S <> nil then
    begin
      CheckEquals(12, S.TriangleCount, 'terminal metal triangles');
      Check(FirstNormal(S).X > 0.9, 'terminal front faces +X');
    end else
      Check(False, 'terminal metal surface');
  end;
end;

{ Maya ASCII (.ma, Resurrection of Evil): a 64 square in Maya's XZ plane
  (two triangles, the second using an edge backwards), a vertex tweak, a
  transform 10 up, a long texture path wrapped in parentheses; a second mesh
  with a clip material (collision only) }
procedure TestMayaModels;
const
  Nl = LineEnding;
var
  M: TD3StaticModel;
  S, Clip: TD3StaticSurface;
  Root: TX3DRootNode;
  Shapes, Visible: Integer;

  procedure CountShapes(const Node: TX3DNode);
  var
    I: Integer;
  begin
    if Node is TShapeNode then
    begin
      Inc(Shapes);
      if TShapeNode(Node).Visible then
        Inc(Visible);
    end;
    if Node is TAbstractGroupingNode then
      for I := 0 to TAbstractGroupingNode(Node).FdChildren.Count - 1 do
        CountShapes(TAbstractGroupingNode(Node).FdChildren[I]);
  end;

begin
  M := TD3StaticModel.Create;
  try
    Check(M.LoadMa(
      '//Maya ASCII 6.0 scene' + Nl +
      'requires maya "6.0";' + Nl +
      'createNode transform -n "Mesh";' + Nl +
      '  setAttr ".t" -type "double3" 0 10 0 ;' + Nl +
      'createNode mesh -n "MeshShape" -p "Mesh";' + Nl +
      '  setAttr -k off ".v";' + Nl +
      '  setAttr ".uvst[0].uvsn" -type "string" "map1";' + Nl +
      '  setAttr -s 4 ".uvst[0].uvsp[0:3]" -type "float2" 0 0 1 0 0 1 1 1;' + Nl +
      '  setAttr -s 1 ".pt[3]" -type "float3" 0 8 0;' + Nl +
      '  setAttr -s 4 ".vt";' + Nl +
      '  setAttr ".vt[0:3]" 0 0 0 64 0 0 0 0 -64' + Nl +
      '    64 0 -64;' + Nl +
      '  setAttr -s 5 ".ed[0:4]" 0 1 0 1 3 0 3 0 0 3 2 0 2 0 0;' + Nl +
      '  setAttr -s 4 ".n[0:3]" -type "float3" 0 1 0 0 1 0 0 1 0 0 1 0;' + Nl +
      '  setAttr -s 2 ".fc[0:1]" -type "polyFaces"' + Nl +
      '    f 3 0 1 2' + Nl +
      '    mu 0 3 0 1 3' + Nl +
      '    f 3 3 4 -3' + Nl +
      '    mu 0 3 3 2 0 ;' + Nl +
      'createNode transform -n "Wall";' + Nl +
      'createNode mesh -n "WallShape" -p "Wall";' + Nl +
      '  setAttr -s 3 ".vt[0:2]" 0 0 0 0 64 0 64 0 0;' + Nl +
      '  setAttr -s 3 ".ed[0:2]" 0 1 0 1 2 0 2 0 0;' + Nl +
      '  setAttr -s 1 ".fc[0]" -type "polyFaces" f 3 0 1 2 ;' + Nl +
      'createNode lambert -n "metal";' + Nl +
      'createNode shadingEngine -n "metalSG";' + Nl +
      'createNode file -n "file1";' + Nl +
      '  setAttr ".ftn" -type "string" (' + Nl +
      '    "Z:/D3XP/base/textures/test/metal.tga");' + Nl +
      'createNode phong -n "clip";' + Nl +
      'createNode shadingEngine -n "clipSG";' + Nl +
      'createNode file -n "file2";' + Nl +
      '  setAttr ".ftn" -type "string" "D:/d3xp/d3xp/textures/common/clip.tga";' + Nl +
      'connectAttr "file1.oc" "metal.c";' + Nl +
      'connectAttr "metal.oc" "metalSG.ss";' + Nl +
      'connectAttr "MeshShape.iog" "metalSG.dsm" -na;' + Nl +
      'connectAttr "file2.oc" "clip.c";' + Nl +
      'connectAttr "clip.oc" "clipSG.ss";' + Nl +
      'connectAttr "WallShape.iog" "clipSG.dsm" -na;' + Nl), 'Maya ASCII model loads');
    CheckEquals(2, M.Surfaces.Count, 'Maya surfaces: one per shading group''s file');
    S := FindSurface(M, 'textures/test/metal');
    Check(S <> nil, 'Maya material from the file node (wrapped path, from base/ on)');
    if S <> nil then
    begin
      CheckEquals(2, S.TriangleCount, 'Maya square: 2 triangles');
      { Maya (x, y, z) is Doom 3's (x, -z, y), then 10 up by the transform }
      Check(TVector3.Equals(S.Positions[1], Vector3(64, 0, 10), 0.001),
        'Maya vertex 1 (64 0 0) at Doom 3 (64 0 10), got ' + S.Positions[1].ToString);
      { vertex 3 (64 0 -64), tweaked 8 up: the first face's third corner }
      Check(TVector3.Equals(S.Positions[2], Vector3(64, 64, 18), 0.001),
        'Maya tweaked vertex 3 at (64 64 18), got ' + S.Positions[2].ToString);
      { the second face: edges 3 (3-2), 4 (2-0) and edge 2 backwards (its end, 0) }
      Check(TVector3.Equals(S.Positions[5], Vector3(0, 0, 10), 0.001),
        'Maya edge used backwards gives its end, got ' + S.Positions[5].ToString);
      Check(FirstNormal(S).Z > 0.9, 'Maya face faces up (counter-clockwise in the file)');
      CheckNear(1, S.TexCoords[2].X, 'Maya u');
      CheckNear(1, S.TexCoords[2].Y, 'Maya v kept (CGE convention)');
      CheckNear(64, M.BoundsMax.Z, 'Maya bounds: the clip wall''s top (Maya y 64)');
      CheckNear(64, M.BoundsMax.Y, 'Maya bounds');
    end;
    Clip := FindSurface(M, 'textures/common/clip');
    Check(Clip <> nil, 'Maya clip surface (path with neither base/ nor a mod: from textures/ on)');
    { a clip surface collides without being drawn }
    Root := M.BuildNode;
    try
      Shapes := 0;
      Visible := 0;
      CountShapes(Root);
      Check(Shapes >= 2, 'a shape for the clip surface too');
      CheckEquals(Shapes - 1, Visible, 'the clip surface''s shape is invisible');
    finally
      Root.Free;
    end;
  finally
    M.Free;
  end;
  Check(IsStaticModelPath('models/david/hell_h1a.MA'), 'IsStaticModelPath: .ma');
end;

procedure TestEfx;
var
  Efx: TD3EfxFile;
  E: TD3ReverbEffect;
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
begin
  CheckEquals('efxs/demo_mars_city1.efx', EfxPathForMap('game/demo_mars_city1'), 'efx path of a map in a directory');
  CheckEquals('efxs/testmap.efx', EfxPathForMap('testmap'), 'efx path');
  CheckNear(0.1, MillibelsToGain(-2000, 0, 1), 'millibels to gain', 1e-5);
  CheckNear(1, MillibelsToGain(500, 0, 1), 'millibels to gain clamped', 1e-5);

  Efx := TD3EfxFile.Create;
  try
    Check(Efx.LoadFromVfs('efxs/testmap.efx'), 'load efxs/testmap.efx');
    CheckEquals(3, Efx.Effects.Count, 'efx effects');
    CheckEquals(0, Efx.UnknownKeys, 'efx: no unknown keys');
    E := Efx.Find('default');
    Check(E <> nil, 'efx: default');
    if E <> nil then
    begin
      Check(E.Reverb.Enabled, 'efx effect enabled');
      CheckNear(1, E.Reverb.Density, 'efx: size 7.5 -> density 1 (clamped)');
      CheckNear(0.3162, E.Reverb.Gain, 'efx: room -1000 mB', 1e-4);
      CheckNear(0.8913, E.Reverb.GainHF, 'efx: room hf -100 mB', 1e-4);
      CheckNear(0.05, E.Reverb.ReflectionsGain, 'efx: reflections -2602 mB', 1e-4);
      CheckNear(1.2589, E.Reverb.LateReverbGain, 'efx: reverb 200 mB', 1e-4);
      CheckNear(0.9943, E.Reverb.AirAbsorptionGainHF, 'efx: air absorption hf -5 mB', 1e-4);
      CheckNear(1.49, E.Reverb.DecayTime, 'efx: decay time');
      CheckNear(5000, E.Reverb.HFReference, 'efx: hf reference');
      Check(E.Reverb.DecayHFLimit, 'efx: flags 0x3f -> decay hf limit');
    end;
    E := Efx.Find('ROOM_A');
    Check(E <> nil, 'efx: find is case-insensitive');
    if E <> nil then
    begin
      CheckNear(1.9 * 1.9 * 1.9 / 16, E.Reverb.Density, 'efx: size 1.9 -> density size^3/16');
      Check(not E.Reverb.DecayHFLimit, 'efx: flags 0x1f -> no decay hf limit');
    end;
    E := Efx.Find('1');
    if E <> nil then
    begin
      CheckNear(10.05, E.Reverb.DecayTime, 'efx "1": decay time');
      CheckNear(0.5, E.Reverb.Diffusion, 'efx "1": diffusion');
      CheckVec3(Vector3(0, 0, -1), E.Reverb.ReflectionsPan, 'efx "1": reflections pan');
      CheckVec3(Vector3(0, 1, 0), E.Reverb.LateReverbPan, 'efx "1": reverb pan');
    end;
    { dhewm3's order: the area number, then the location, then "default" }
    CheckEquals('1', Efx.Select(1, 'room_b').Name, 'efx select: by area number first');
    CheckEquals('room_a', Efx.Select(0, 'room_a').Name, 'efx select: by location');
    CheckEquals('default', Efx.Select(0, 'nowhere').Name, 'efx select: default');
    CheckEquals('default', Efx.Select(-1, '').Name, 'efx select: outside the areas');

    { keys without quotes, and other versions }
    Check(Efx.LoadFromText('Version 1 reverb "x" {' + LineEnding +
      'room hf -2000' + LineEnding + 'decay time 2.5' + LineEnding + '}'), 'efx: unquoted keys');
    CheckEquals(1, Efx.Effects.Count, 'efx: one effect');
    if Efx.Effects.Count = 1 then
    begin
      CheckNear(0.1, Efx.Effects[0].Reverb.GainHF, 'efx: unquoted "room hf"', 1e-4);
      CheckNear(2.5, Efx.Effects[0].Reverb.DecayTime, 'efx: unquoted "decay time"');
    end;
    Check(Efx.Select(0, '') = nil, 'efx select: nothing without a default');
    Check(not Efx.LoadFromText('Version 2 reverb "x" { }'), 'efx: unknown version');
    CheckEquals(0, Efx.Effects.Count, 'efx: no effects from an unknown version');
  finally
    Efx.Free;
  end;

  { locations spread through the doorway's portal only while the door is
    open; it is closed when the map spawns }
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for locations');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    CheckEquals('room_a', Game.LocationOfArea(0), 'room A location (lowercase)');
    CheckEquals('room_b', Game.LocationOfArea(1), 'room B location (the closed door blocks room A''s)');
    CheckEquals('room_a', Game.LocationAt(D3ToCge(Vector3(-160, -160, 40))), 'location at the player start');
    CheckEquals('', Game.LocationOfArea(-1), 'no location outside');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestTriggers;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  LightTrig, I: Integer;
  Relay: TD3MapEntity;
begin
  { the map in a world, like in a viewport (sound sources need one) }
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for triggers');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    CheckEquals(8, Game.Triggers.Count, 'eight trigger volumes (trigger_once_1, trigger_once_cin, trigger_hurt_1, trigger_flashlight_1, trigger_frame_1, trigger_name_1, trigger_noclient_1, trigger_touch_1)');
    if Game.Triggers.Count <> 2 then
      Exit;
    { the volume comes from the .cm model at the entity origin (330 0 56):
      x 306..354, Doom 3 z 0..112 = CGE y }
    CheckNear(306, Game.Triggers[0].Box.Data[0].X, 'trigger volume min x');
    CheckNear(354, Game.Triggers[0].Box.Data[1].X, 'trigger volume max x');
    CheckNear(112, Game.Triggers[0].Box.Data[1].Y, 'trigger volume top');

    LightTrig := Map.FindLight('light_trig');
    Check(LightTrig >= 0, 'light_trig exists');
    if LightTrig < 0 then
      Exit;
    Check(not Map.Light(LightTrig).StartOn, 'light_trig starts off');

    { the player outside: nothing fires }
    Game.Update(0.1, D3ToCge(Vector3(200, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Check(not Game.Triggers[0].Disabled, 'trigger waits outside');
    { the player inside: trigger_once fires trigger_relay_1 (delay 0.5) }
    Game.Update(0.1, D3ToCge(Vector3(330, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Check(Game.Triggers[0].Disabled, 'trigger_once fired once');
    Check(not Map.Light(LightTrig).StartOn, 'light waits for the relay delay');
    for I := 1 to 7 do
      Game.Update(0.1, D3ToCge(Vector3(200, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Check(Map.Light(LightTrig).StartOn, 'relay switched light_trig on after 0.5 s');

    { activating a light again toggles it off }
    Relay := Game.FindEntity('trigger_relay_1');
    Check(Relay <> nil, 'find trigger_relay_1 by name');
    if Relay <> nil then
    begin
      Game.Activate(Relay);
      for I := 1 to 7 do
        Game.Update(0.1, D3ToCge(Vector3(200, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
      Check(not Map.Light(LightTrig).StartOn, 'activating the relay again switches the light off');
    end;
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

type
  { Entities 1 (busy until released) and 2 (with a script object) for
    TestScriptVM; events are logged in Calls. }
  TTestScriptHost = class(TD3ScriptHost)
    Busy: Boolean;
    Obj: TD3ScriptObject;
    Calls: TStringList;
    Printed: String;
    constructor Create;
    destructor Destroy; override;
    function FindEntity(const AName: String): Integer; override;
    function EntityObject(const E: Integer): TD3ScriptObject; override;
    function EntityBusy(const E: Integer): Boolean; override;
    function CallEvent(const Thread: TD3ScriptThread; const Target: Integer;
      const Event: TD3ScriptEvent; const Args: TD3ValueArray;
      var EventResult: TD3Value): Boolean; override;
    procedure Print(const S: String); override;
  end;

constructor TTestScriptHost.Create;
begin
  inherited;
  Calls := TStringList.Create;
end;

destructor TTestScriptHost.Destroy;
begin
  Calls.Free;
  Obj.Free;
  inherited;
end;

function TTestScriptHost.FindEntity(const AName: String): Integer;
begin
  if AName = 'mover' then
    Result := 1
  else
  if AName = 'thing' then
    Result := 2
  else
    Result := 0;
end;

function TTestScriptHost.EntityObject(const E: Integer): TD3ScriptObject;
begin
  if E = 2 then
    Result := Obj
  else
    Result := nil;
end;

function TTestScriptHost.EntityBusy(const E: Integer): Boolean;
begin
  Result := (E = 1) and Busy;
end;

function TTestScriptHost.CallEvent(const Thread: TD3ScriptThread; const Target: Integer;
  const Event: TD3ScriptEvent; const Args: TD3ValueArray; var EventResult: TD3Value): Boolean;
var
  S: String;
  I: Integer;
begin
  S := Format('%d.%s(', [Target, Event.Name]);
  for I := 0 to High(Args) do
  begin
    if I > 0 then
      S := S + ',';
    S := S + D3ValueToString(Args[I]);
  end;
  Calls.Add(S + ')');
  if Event.Name = 'getName' then
    EventResult := D3StringValue('ent' + IntToStr(Target));
  Result := True;
end;

procedure TTestScriptHost.Print(const S: String);
begin
  Printed := Printed + S;
end;

const
  TestScriptSource =
    '#define TWICE( x ) ( (x) * 2 )' + LineEnding +
    '#define ANSWER 42' + LineEnding +
    '#ifndef ANSWER' + LineEnding +
    'this is not compiled' + LineEnding +
    '#endif' + LineEnding +
    'scriptEvent void wait( float time );' + LineEnding +
    'scriptEvent void waitFor( entity mover );' + LineEnding +
    'scriptEvent void waitFrame();' + LineEnding +
    'scriptEvent void waitForThread( float threadNumber );' + LineEnding +
    'scriptEvent void killthread( string threadName );' + LineEnding +
    'scriptEvent void print( string text );' + LineEnding +
    'scriptEvent void trigger( entity ent );' + LineEnding +
    'scriptEvent string getName();' + LineEnding +
    'scriptEvent void move( float dir, float dist );' + LineEnding +
    'float prec1, prec2, prec3, prec4, prec5, macro1, int1;' + LineEnding +
    'vector v = ''1 2 3'';' + LineEnding +
    'float dot, comp;' + LineEnding +
    'string str;' + LineEnding +
    'float loops, fact, steps, waited, after, killed, threaded;' + LineEnding +
    'float objresult, field1;' + LineEnding +
    'object base { float hits; float value(); void hit(); };' + LineEnding +
    'object derived : base { float value(); };' + LineEnding +
    'float base::value() { return 1; }' + LineEnding +
    'float derived::value() { return 2 + hits; }' + LineEnding +
    'void base::hit() { hits++; }' + LineEnding +
    'namespace ns {' + LineEnding +
    '  float factorial( float n ) { if ( n <= 1 ) { return 1; } return n * factorial( n - 1 ); }' + LineEnding +
    '  void counter() { while ( 1 ) { steps++; sys.waitFrame(); } }' + LineEnding +
    '}' + LineEnding +
    'void waiter() { sys.wait( 1 ); waited = 1; }' + LineEnding +
    'void main() {' + LineEnding +
    '  float i, t;' + LineEnding +
    '  prec1 = 2 + 3 * 4;' + LineEnding +           // 14
    '  prec2 = 1 | 2 + 4;' + LineEnding +           // (1 | 2) + 4 = 7: | is a priority 3 operator
    '  prec3 = 2 * 3 == 6;' + LineEnding +          // 1
    '  prec4 = 10 - 4 - 3;' + LineEnding +          // 3
    '  prec5 = -2 * -3;' + LineEnding +             // 6
    '  macro1 = TWICE( ANSWER + 1 );' + LineEnding +  // 86
    '  int1 = int( 7.9 ) + 8 % 3;' + LineEnding +   // 9
    '  dot = v * ''1 1 1'';' + LineEnding +         // 6
    '  v_y = 5;' + LineEnding +
    '  comp = v_y + v_z;' + LineEnding +            // 8
    '  str = "a" + 1.5 + "b" + 2;' + LineEnding +   // a1.5b2
    '  for ( i = 0; i < 10; i++ ) { if ( i == 2 ) { continue; } if ( i == 5 ) { break; } loops += i; }' + LineEnding + // 0+1+3+4 = 8
    '  do { loops = loops + 100; } while ( loops < 300 );' + LineEnding + // 308
    '  fact = ns::factorial( 5 );' + LineEnding +    // 120
    '  thread ns::counter();' + LineEnding +
    '  t = thread waiter();' + LineEnding +
    '  sys.waitFor( $mover );' + LineEnding +
    '  sys.waitForThread( t );' + LineEnding +
    '  after = waited;' + LineEnding +
    '  sys.killthread( "ns::counter" );' + LineEnding +
    '  killed = steps;' + LineEnding +
    '  $thing.hit();' + LineEnding +
    '  $thing.hit();' + LineEnding +
    '  objresult = $thing.value();' + LineEnding +  // derived: 2 + 2 hits
    '  sys.trigger( $mover );' + LineEnding +
    '  $mover.move( -1, 64 );' + LineEnding +
    '  sys.print( $mover.getName() + "\n" );' + LineEnding +
    '  $null_entity.move( 1, 2 );' + LineEnding +
    '}' + LineEnding;

procedure TestScriptVM;
var
  VM: TD3ScriptVM;
  Host: TTestScriptHost;
  T: TD3ScriptThread;
  I: Integer;
  Steps: Single;
begin
  VM := TD3ScriptVM.Create;
  Host := TTestScriptHost.Create;
  try
    VM.Host := Host;
    try
      VM.CompileText(TestScriptSource, 'test.script');
    except
      on E: ED3ScriptError do
      begin
        Check(False, 'test script compiles: ' + E.Message);
        Exit;
      end;
    end;
    Check(VM.FindFunction('ns::factorial') <> nil, 'namespaced function');
    Check(VM.FindType('derived') <> nil, 'object type');
    if VM.FindType('derived') = nil then
      Exit;
    Host.Obj := TD3ScriptObject.Create(VM.FindType('derived'));
    Host.Busy := True;
    T := VM.StartThread(VM.FindFunction('main'));
    Check(T <> nil, 'main waits for the mover');
    CheckNear(14, VM.GlobalValue('prec1').F, '2 + 3 * 4');
    CheckNear(7, VM.GlobalValue('prec2').F, '1 | 2 + 4 (| has * priority)');
    CheckNear(1, VM.GlobalValue('prec3').F, '2 * 3 == 6');
    CheckNear(3, VM.GlobalValue('prec4').F, '10 - 4 - 3 (left associative)');
    CheckNear(6, VM.GlobalValue('prec5').F, 'unary minus');
    CheckNear(86, VM.GlobalValue('macro1').F, 'macro with a parameter');
    CheckNear(9, VM.GlobalValue('int1').F, 'int() and %');
    CheckNear(6, VM.GlobalValue('dot').F, 'vector * vector is the dot product');
    CheckNear(8, VM.GlobalValue('comp').F, 'vector components v_y / v_z');
    CheckEquals('a1.5b2', VM.GlobalValue('str').S, 'string concatenation');
    CheckNear(308, VM.GlobalValue('loops').F, 'for / continue / break / do-while');
    CheckNear(120, VM.GlobalValue('fact').F, 'recursion');
    CheckNear(1, VM.GlobalValue('steps').F, 'a thread runs at once until it waits');
    { frames: the mover keeps main waiting }
    for I := 1 to 3 do
      VM.Update(0.1 * I);
    Check(VM.ThreadByNumber(T.Number) <> nil, 'main still waits for the busy mover');
    Host.Busy := False;
    VM.Update(0.4);
    CheckNear(0, VM.GlobalValue('after').F, 'main now waits for the waiter thread');
    VM.Update(1.1);
    { main wakes up the frame after the waiter ended }
    VM.Update(1.15);
    CheckNear(1, VM.GlobalValue('after').F, 'sys.wait( 1 ) and waitForThread');
    Steps := VM.GlobalValue('killed').F;
    Check(Steps >= 5, 'the counter thread ran every frame');
    VM.Update(1.25);
    CheckNear(Steps, VM.GlobalValue('steps').F, 'killthread stopped the counter');
    CheckNear(2, Host.Obj.Fields[0].F, 'object field updated by a method');
    CheckNear(4, VM.GlobalValue('objresult').F, 'virtual method of the derived type');
    Check(Host.Calls.IndexOf('0.trigger(1)') >= 0, 'sys.trigger goes to the host');
    Check(Host.Calls.IndexOf('1.move(-1,64)') >= 0, 'entity event with arguments');
    CheckEquals('ent1' + #10, Host.Printed, 'event result used in an expression');
    CheckEquals(0, VM.ThreadCount, 'all threads ended');
  finally
    VM.Free;
    Host.Free;
  end;

  { a thread's turns between two updates (the weapon's script gets one per
    60 Hz game tic in a long frame) }
  VM := TD3ScriptVM.Create;
  try
    VM.CompileText(
      'scriptEvent void waitFrame();' + LineEnding +
      'scriptEvent void wait( float time );' + LineEnding +
      'float tics;' + LineEnding +
      'float late;' + LineEnding +
      'void main() { while ( 1 ) { tics++; sys.waitFrame(); } }' + LineEnding +
      'void sleeper() { sys.wait( 0.5 ); late = 1; }' + LineEnding, 'tics.script');
    T := VM.StartThread(VM.FindFunction('main'));
    CheckNear(1, VM.GlobalValue('tics').F, 'the tic counter started');
    for I := 1 to 5 do
      VM.UpdateThread(T, I / 60);
    CheckNear(6, VM.GlobalValue('tics').F, 'UpdateThread: a turn per call');
    VM.Update(0.1);
    CheckNear(7, VM.GlobalValue('tics').F, 'and the update''s turn');
    T := VM.StartThread(VM.FindFunction('sleeper'));
    VM.UpdateThread(T, 0.3);
    CheckNear(0, VM.GlobalValue('late').F, 'UpdateThread: a waiting thread waits');
    VM.UpdateThread(T, 0.7);
    CheckNear(1, VM.GlobalValue('late').F, 'UpdateThread: it goes on at its time');
    VM.UpdateThread(T, 0.8);
    VM.UpdateThread(nil, 0.9);
  finally
    VM.Free;
  end;
end;

{ The test map's scripts (maps/testmap.script) run by a TD3Game. }
procedure TestMapScripts;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Lift, Bar: TD3BrushEntity;
  LightTrig, I: Integer;
  Away: TVector3;
  Box: TBox3D;
  Mid: Single;
  GuisBefore: Integer;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for scripts');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Check(Game.Script <> nil, 'the test map''s scripts compile');
    Lift := Map.FindBrush('lift_1');
    Bar := Map.FindBrush('bar_1');
    LightTrig := Map.FindLight('light_trig');
    Check((Lift <> nil) and (Bar <> nil) and (LightTrig >= 0), 'lift_1, bar_1, light_trig exist');
    if (Game.Script = nil) or (Lift = nil) or (Bar = nil) or (LightTrig < 0) then
      Exit;
    CheckEquals(62, Game.Script.FunctionCount, 'script functions');
    CheckNear(4, Lift.Scene.Translation.Y, 'lift starts on the floor');
    Away := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    { main starts on the first frame: the lift goes up 64 in 2 s (accelerating
      for 0.5 s, decelerating for 0.5 s); the bar turns in 1 s }
    for I := 1 to 11 do
      Game.Update(0.1, Away);
    Mid := Lift.Scene.Translation.Y;
    Check((Mid > 20) and (Mid < 52), Format('lift half way after 1 s (%.1f)', [Mid]));
    CheckNear(1, Game.Script.GlobalValue('bar_turned').F, 'sys.waitFor( $bar_1 ) returned');
    { the bar reached along local +x (east): turned by yaw +90 it reaches
      north, Doom 3 y -300..-252 = CGE z 252..300 }
    Box := Bar.Scene.BoundingBox;
    CheckNear(596, Box.Data[0].X, 'turned bar min x', 0.5);
    CheckNear(604, Box.Data[1].X, 'turned bar max x', 0.5);
    CheckNear(252, Box.Data[0].Z, 'turned bar min z (Doom 3 -y)', 0.5);
    CheckNear(300, Box.Data[1].Z, 'turned bar max z', 0.5);
    for I := 1 to 11 do
      Game.Update(0.1, Away);
    CheckNear(4 + 64, Lift.Scene.Translation.Y, 'lift up after 2 s');
    CheckEquals(3, Game.Script.ThreadCount, 'the lift loop, main (waiting to move bar_1 along its curve) and the weapon''s thread run');
    { trigger_once_1's "call" runs test_trigger_called on the next frame }
    GuisBefore := GuiCacheCount;
    Game.Update(0.1, D3ToCge(Vector3(330, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Game.Update(0.1, Away);
    CheckNear(1, Game.Script.GlobalValue('trigger_calls').F, 'the trigger''s call key ran');
    CheckEquals('TRIGGERED', Map.FindBrush('panel_1').Entity.Value('gui_parm1'), 'setGuiParm set the key');
    { the panel's screen shows that state already; another value redraws it }
    CheckEquals(0, Map.SetGuiParm(Map.FindBrush('panel_1').Entity, 'gui_parm1', 'TRIGGERED'),
      'setGuiParm redrew the panel''s GUI (same value: nothing to redraw)');
    CheckEquals(1, Map.SetGuiParm(Map.FindBrush('panel_1').Entity, 'gui_parm1', 'AREA A'),
      'SetGuiParm redraws the GUI screen for a new value');
    Check(GuiCacheCount >= GuisBefore, 'GUI states are cached');
    for I := 1 to 12 do
      Game.Update(0.1, Away);
    Check(Map.Light(LightTrig).StartOn, 'the relay switched light_trig on');
    CheckNear(0, Map.Light(LightTrig).Parms.Parms[0], 'setColor: red 0');
    CheckNear(1, Map.Light(LightTrig).Parms.Parms[1], 'setColor: green 1');
    for I := 1 to 20 do
      Game.Update(0.1, Away);
    CheckNear(0, Map.Light(LightTrig).Fade, 'fadeOutLight( 1 ) faded the light out');
    CheckNear(1, Game.Script.GlobalValue('lift_trips').F, 'the lift went up and down once');
    CheckNear(4, Lift.Scene.Translation.Y, 'lift back down');
    { bar_1 followed spline_1 (2 s, from 2 s after its turn) to its end }
    CheckNear(1, Game.Script.GlobalValue('bar_splined').F, 'startSpline: waitFor returned');
    CheckNear(750, Bar.Scene.Translation.X, 'bar_1 at the curve''s end x', 0.5);
    CheckNear(250, Bar.Scene.Translation.Z, 'bar_1 at the curve''s end (Doom 3 y -250)', 0.5);
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestCinematics;
var
  Anim: TD3CameraAnim;
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Origin, Fwd, Up, P, D, U, Feet: TVector3;
  Fov, Yaw: Single;
  I: Integer;
  Away: TVector3;
  Blob: TD3ModelEntity;
  Light5: Integer;
  Light5On: Boolean;
  FullColor: TVector3;
  Walk: Single;
begin
  Anim := TD3CameraAnim.Create;
  try
    Check(Anim.LoadFromVfs(D3CameraAnimPath('models/md5/cameras/test_flyby.camera')),
      'load test_flyby.md5camera (decls say .camera)');
    CheckEquals(73, Length(Anim.Frames), 'camera frames');
    CheckEquals(1, Length(Anim.Cuts), 'camera cuts');
    { 73 frames, one of them skipped at the cut: 71 frame steps at 24 fps }
    CheckNear(71 / 24, Anim.Duration, 'camera anim duration');
    Anim.Sample(0, Origin, Fwd, Up, Fov);
    CheckNear(380, Origin.X, 'first frame origin x');
    CheckNear(1, Fwd.Y, 'first shot looks north (+Y)');
    CheckNear(1, Up.Z, 'first shot up is +Z');
    CheckNear(90, Fov, 'first shot fov');
    { before the cut, the first shot's last frame (no blend into the next shot) }
    Anim.Sample(36.5 / 24, Origin, Fwd, Up, Fov);
    CheckNear(700, Origin.X, 'just before the cut: the first shot''s end');
    { after the cut (Doom 3 skips frame 37): the balcony shot }
    Anim.Sample(37.5 / 24, Origin, Fwd, Up, Fov);
    CheckNear(800, Origin.X, 'after the cut: the second shot''s origin');
    CheckNear(70, Fov, 'after the cut: the second shot''s fov');
    Check(Fwd.X < 0, 'second shot looks back west');
  finally
    Anim.Free;
  end;

  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    { md5 models too: the cinematic's idAnimated blob }
    Check(Map.LoadMap('testmap'), 'load testmap for cinematics');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Blob := Map.FindModelEntity('animated_blob_1');
    Check(Blob <> nil, 'animated_blob_1 built');
    if Blob = nil then
      Exit;
    CheckEquals(3, Game.Animated.Count, 'two idAnimated entities (the cinematic''s, the x-ray window''s) and an idAI cinematic');
    Check(not Blob.Holder.Exists, 'the idAnimated blob is hidden until triggered');
    { def_head: a head model at the "head" joint (Doom 3 z 76 = CGE y) }
    Check(Blob.HeadInstance <> nil, 'def_head built a head');
    if Blob.HeadInstance <> nil then
      CheckNear(76, Blob.HeadHolder.Translation.Y, 'the head sits at the head joint', 1);
    Light5 := Map.FindLight('light_5');
    Light5On := Map.Light(Light5).StartOn;
    Away := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    { walk into trigger_once_cin: fade to black in 0.3 s, then the camera }
    Game.Update(0.1, D3ToCge(Vector3(340, -340, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Check(not Game.CinematicActive, 'no camera before the relay''s delay');
    for I := 1 to 3 do
      Game.Update(0.1, Away);
    CheckNear(1, Game.FadeColor.W, 'trigger_fade faded to black', 0.05);
    Game.Update(0.1, Away);
    Check(Game.CinematicActive, 'the relay started the camera');
    Check(Blob.Holder.Exists, 'the relay showed the idAnimated blob');
    Walk := Blob.Instance.AnimLength;
    Check(Walk > 0, 'the blob plays its walk anim');
    CheckEquals('test_cam_1', Game.CinematicName, 'cinematic camera name');
    Game.CinematicView(P, D, U, Fov);
    CheckNear(380, CgeToD3(P).X, 'cinematic view at the anim''s first frames', 30);
    CheckNear(-1, D.Z, 'cinematic view looks north (CGE -Z)', 0.01);
    Check(Game.FadeColor.W < 1, 'fading back in');
    for I := 1 to 6 do
      Game.Update(0.1, Away);
    CheckNear(0, Game.FadeColor.W, 'faded in after 0.5 s');
    { the anim lasts 71 / 24 s, then the camera fires info_player_teleport_1 }
    for I := 1 to 30 do
      Game.Update(0.1, Away);
    Check(not Game.CinematicActive, 'the camera stopped at the anim''s end');
    Check(Game.TakeTeleport(Feet, Yaw), 'the camera''s target teleports the player');
    CheckNear(500, CgeToD3(Feet).X, 'teleport x');
    CheckNear(200, CgeToD3(Feet).Y, 'teleport y');
    CheckNear(180, Yaw, 'teleport yaw');
    Check(not Game.TakeTeleport(Feet, Yaw), 'a teleport is taken once');
    { "cycle" "2": the walk twice since the relay, then "remove" and the target }
    for I := 1 to Round(Walk * 2 * 10) do
      Game.Update(0.1, Away);
    Check(not Blob.Holder.Exists, 'the idAnimated blob is removed after its anim');
    Check(Map.Light(Light5).StartOn <> Light5On, 'the blob''s anim end fired its target (light_5)');

    { an idAI with num_cinematics (idAI::PlayCinematic): no AI script,
      hidden until activated, then anim1 and anim2 one after the other,
      hidden after them, its targets fired }
    Blob := Map.FindModelEntity('cinematic_blob_1');
    Check(Blob <> nil, 'cinematic_blob_1 built');
    if Blob = nil then
      Exit;
    Walk := 0;
    for I := 0 to Game.Actors.Count - 1 do
      if Game.Actors[I].Model = Blob then
        Walk := 1;
    CheckNear(0, Walk, 'a num_cinematics AI runs no AI script');
    Check(not Blob.Holder.Exists, 'a num_cinematics AI is hidden until activated');
    Light5 := Map.FindLight('light_trig');
    Light5On := Map.Light(Light5).StartOn;
    Game.Activate(Blob.Entity);
    Check(Blob.Holder.Exists, 'activated, it shows');
    Walk := Blob.Instance.AnimLength;
    Check(Walk > 0, 'it plays anim1 (walk)');
    for I := 1 to Round(Walk * 10) + 1 do
      Game.Update(0.1, Away);
    Check(Blob.Holder.Exists, 'after anim1, anim2 plays');
    for I := 1 to Round(Blob.Instance.AnimLength * 10) + 2 do
      Game.Update(0.1, Away);
    Check(not Blob.Holder.Exists, 'hidden after its last anim');
    Check(Map.Light(Light5).StartOn <> Light5On, 'the cinematic''s end fired its target (light_trig)');

    { a "break" light: the first toggle breaks it (idLight::BecomeBroken:
      parm7 1, its targets fired, still on), the next ones toggle it }
    I := Map.FindLight('light_break_1');
    Check(I >= 0, 'light_break_1 built');
    if I < 0 then
      Exit;
    Light5On := Map.Light(Light5).StartOn;
    CheckNear(0, Map.Light(I).Parms.Parms[7], 'light_break_1 not broken at the start');
    { idLight::Event_SetSoundHandles: the light it targets has its sound }
    Map.SetLightSound(Light5, -1);
    Game.Update(0.1, Away);
    CheckNear(Map.Light(I).Parms.Sound, Map.Light(Light5).Parms.Sound, 'a lamp''s sound drives the light it targets');
    Check((Decls.SoundShader('test_breakable') <> nil) and
      (Decls.SoundShader('test_breakable').AltSound = 'test_door'), 'a sound shader''s altSound');
    Game.Activate(Map.Light(I).Entity);
    Game.Update(0.1, Away);
    CheckNear(1, Map.Light(I).Parms.Parms[7], 'a break light breaks on its first toggle (parm7 1)');
    Check(Map.Light(I).StartOn, 'a broken light stays on');
    FullColor := Map.Light(I).Color;
    Check(Map.Light(Light5).StartOn <> Light5On, 'breaking fires its targets (light_trig)');
    Light5On := Map.Light(Light5).StartOn;
    Game.Activate(Map.Light(I).Entity);
    Game.Update(0.1, Away);
    Check(Map.Light(I).StartOn and (Map.Light(I).Level = 1), 'the next toggle dims it to level 1 of 2');
    CheckNear(FullColor.Z / 2, Map.Light(I).Color.Z, 'half as bright');
    Check(Map.Light(Light5).StartOn = Light5On, 'and fires no targets');
    Game.Activate(Map.Light(I).Entity);
    Check(not Map.Light(I).StartOn, 'the last level switches it off');
    Game.Activate(Map.Light(I).Entity);
    Check(Map.Light(I).StartOn and (Map.Light(I).Level = 2), 'then on again');
    CheckNear(FullColor.Z, Map.Light(I).Color.Z, 'at its full level');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ A character running its AI script (test map: test_walker_1). }
procedure TestActors;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  I: Integer;
  Away, Pos: TVector3;
  SawWalk: Boolean;
  RemoveMe: TRemoveType;
  HeadM: TMatrix4;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for actors');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    CheckEquals(8, Game.Actors.Count, 'eight actors (mapdef_blob_1, blob_scripted_1, test_walker_1, blob_ranged_1, blob_flyer_1, blob_dodger_1, blob_thrower_1, test_stepper_1)');
    A := nil;
    for I := 0 to Game.Actors.Count - 1 do
      if Game.Actors[I].Model.Entity.Name = 'test_walker_1' then
        A := Game.Actors[I];
    if A = nil then
      Exit;
    Away := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 1 to 3 do
      Game.Update(0.1, Away);
    { init -> setNextState -> state_Begin, which starts the legs' state }
    CheckEquals('state_Begin', A.StateName, 'init set the state');
    CheckEquals('Legs_Idle', A.Channels[2].StateName, 'animState on the legs');
    CheckEquals('idle', A.Channels[2].AnimName, 'idleAnim on the legs');
    { activation: AI_ACTIVATED, then the walk }
    Game.Activate(Game.FindEntity('test_walker_1'));
    SawWalk := False;
    for I := 1 to 40 do
    begin
      Game.Update(0.1, Away);
      if (A.Channels[2].StateName = 'Legs_Walk') and (A.Channels[2].AnimName = 'walk') then
        SawWalk := True;
    end;
    Check(SawWalk, 'AI_FORWARD switched the legs to Legs_Walk playing walk');
    CheckNear(1, Game.Script.GlobalValue('walker_done').F, 'the character reached state_Done');
    Pos := CgeToD3(A.Model.Holder.Translation);
    CheckNear(-80, Pos.X, 'the character walked to path_corner_1 x', 1);
    CheckNear(60, Pos.Y, 'the character walked to path_corner_1 y', 1);
    CheckNear(90, A.Yaw, 'turnTo( 90 ) turned it north');
    CheckEquals('Legs_Idle', A.Channels[2].StateName, 'the legs are idle again');
    { talking: the use key in front of it (TALK_OK since state_Done) }
    Check(A.Model.HeadInstance <> nil, 'it has a head (def_head)');
    Pos := CgeToD3(A.Model.Holder.Translation);
    Game.Use(D3ToCge(Pos + Vector3(0, 60, 0)) + Vector3(0, 48, 0), D3ToCge(Vector3(0, -1, 0)));
    CheckEquals(PlayerHandle, A.TalkTarget, 'Use made the player its talk target (AI_TALK)');
    { it looks at the player (lookAt): the player steps to its right
      (north-east of it, 45 degrees right of its facing north) }
    Away := D3ToCge(Pos + Vector3(60, 60, 0)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 1 to 10 do
    begin
      Game.Update(0.1, Away);
      RemoveMe := rtNone;
      Map.Update(0.1, RemoveMe);
    end;
    CheckNear(-45, A.LookAngles.Y, 'lookAt( $player1 ) turned its head right', 3);
    Check(A.Model.Instance.JointTransform('head', HeadM), 'head joint');
    Pos := CgeToD3(HeadM.MultDirection(D3ToCge(Vector3(1, 0, 0))));
    CheckNear(-45, RadToDeg(ArcTan2(Pos.Y, Pos.X)), 'the head joint (the head on it) turned', 3);
    { the head's talk_primary lasts 2 s }
    for I := 1 to 20 do
    begin
      Game.Update(0.1, Away);
      RemoveMe := rtNone;
      Map.Update(0.1, RemoveMe);
    end;
    CheckNear(1, Game.Script.GlobalValue('walker_talks').F, 'it said its line (head talk_primary) once');
    CheckEquals(0, A.TalkTarget, 'setTalkTarget( $null_entity ) ended the talk');
    { idPlayer::UpdateFocus / Weapon_NPC: looking at it within 80, the attack
      button talks (the talk cursor, the weapon lowered) }
    Pos := CgeToD3(A.Model.Holder.Translation);
    Away := D3ToCge(Pos + Vector3(0, 60, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.PlayerViewDir := D3ToCge(Vector3(0, -1, -0.3)).Normalize;
    for I := 1 to 3 do
      Game.Update(0.1, Away);
    Check(Game.TalkFocus = A, 'looking at it: the talk focus');
    Game.Attack := True;
    Game.Update(0.1, Away);
    Game.Attack := False;
    CheckEquals(PlayerHandle, A.TalkTarget, 'the attack button talked to it');
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    Game.Update(0.1, Away);
    Check(Game.TalkFocus = nil, 'looking away: no talk focus');
    { idTarget_CallObjectFunction: target_altpath_1 runs its method }
    Game.Activate(Game.FindEntity('target_altpath_1'));
    for I := 1 to 2 do
      Game.Update(0.1, Away);
    CheckNear(1, Game.Script.GlobalValue('walker_alt_path').F, 'target_ai_followalternatepath1 called follow_alternate_path1');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ A monster running its AI script (test map: blob_scripted_1). }
procedure TestScriptedMonster;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M: TD3Monster;
  I: Integer;
  Eye, Target: TVector3;
  RemoveMe: TRemoveType;

  { the game, and the map's md5 animations (their frame commands) }
  procedure Step;
  begin
    Game.Update(0.1, Eye);
    RemoveMe := rtNone;
    Map.Update(0.1, RemoveMe);
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the scripted monster');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    A := nil;
    for I := 0 to Game.Actors.Count - 1 do
      if Game.Actors[I].Model.Entity.Name = 'blob_scripted_1' then
        A := Game.Actors[I];
    Check(A <> nil, 'blob_scripted_1 runs its script');
    if A = nil then
      Exit;
    Check(A.Monster <> nil, 'the scripted monster has its game monster (health, shots)');
    { only this one hunts: the others (simple AI) sleep }
    for M in Game.Monsters do
      if M.Actor = nil then
        M.Dormant := True;
    { the player on the balcony, 100 units west of it, in its view }
    Eye := D3ToCge(Vector3(740, 300, 96)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 1 to 5 do
      Step;
    CheckEquals('state_Combat', A.StateName, 'it saw the player: state_Combat');
    for I := 1 to 30 do
      Step;
    Check(Game.Health < 100, Format('its melee frame command hurt the player (health %d)', [Game.Health]));
    Check(Abs(CgeToD3(A.Model.Holder.Translation).X - 740) < 80, 'it came to the player');
    { shoot it (40 health, 14 per shot) }
    for I := 1 to 20 do
    begin
      Target := A.Model.Holder.Translation + Vector3(0, 36, 0);
      Game.Fire(Eye, (Target - Eye).Normalize);
      Step;
      if A.Monster.State = msDead then
        Break;
    end;
    Check(A.Monster.State = msDead, 'shot dead');
    for I := 1 to 3 do
      Step;
    CheckNear(1, Game.Script.GlobalValue('monster_killed').F, 'death started state_Killed');
    Check(not A.Thinking, 'stopThinking');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ A scripted monster throwing projectiles (launch_missile frame command). }
procedure TestAas;
var
  Aas: TD3AasFile;
  Path: TD3AasPath;
begin
  Aas := TD3AasFile.Create;
  try
    Check(Aas.LoadFromVfs('maps/testmap.aas48'), 'load testmap.aas48');
    CheckEquals(5, Length(Aas.Areas), 'AAS areas (with the dummy 0)');
    CheckEquals(7, Aas.ReachCount, 'AAS reachabilities');
    CheckEquals(1, Aas.PointAreaNum(Vector3(0, 0, 10)), 'room A is area 1');
    CheckEquals(2, Aas.PointAreaNum(Vector3(264, 0, 10)), 'the doorway is area 2');
    CheckEquals(3, Aas.PointAreaNum(Vector3(400, 0, 10)), 'room B is area 3');
    CheckEquals(4, Aas.PointAreaNum(Vector3(800, 0, 100)), 'the balcony is area 4');
    CheckEquals(0, Aas.PointAreaNum(Vector3(800, 0, 10)), 'under the balcony is solid');
    CheckEquals(0, Aas.PointAreaNum(Vector3(264, 100, 10)), 'the wall beside the doorway is solid');
    CheckEquals(4, Aas.OriginAreaNum(Vector3(840, 300, 96)), 'blob_scripted_1 stands in area 4');
    Check(Aas.FindPath(4, 1, WalkingTravelFlags, Path), 'a path from the balcony to room A');
    CheckEquals(3, Length(Path), 'balcony -> room B -> doorway -> room A');
    if Length(Path) = 3 then
    begin
      CheckEquals(4, Path[0].Area, 'the path starts on the balcony');
      CheckEquals(2, Aas.Areas[Path[1].Area].Reach[Path[1].Reach].ToArea, 'then to the doorway');
      CheckEquals(1, Aas.Areas[Path[2].Area].Reach[Path[2].Reach].ToArea, 'then into room A');
    end;
    Check(not Aas.FindPath(3, 4, TFL_WALKOFFLEDGE, Path), 'no way up with walk off ledge only');
    Check(Aas.FindPath(2, 2, WalkingTravelFlags, Path) and (Length(Path) = 0), 'the same area: an empty path');
  finally
    Aas.Free;
  end;
end;

{ Monsters and characters against the player's box (CONTENTS_BODY):
  blob_scripted_1 (32 wide, 72 high) on the balcony, the player 80 west. }
procedure TestBodies(const Game: TD3Game; const A: TD3Actor);
var
  Was, Feet, P, Lo, Hi, Goal: TVector3;
  Phys: TD3PlayerPhysics;
  Way: Doom3World.TD3PointArray;
  Who: String;
  Straight: Boolean;
  I: Integer;
  Door, M: TD3Mover;
  Route: TD3Route;
  Path: TD3AasPath;
  Brush: TD3BrushEntity;
  Cm: TD3CollisionModel;
  ClipMaterial: String;
  ClipCoords: TVector3List;
  ClipIndexes: TInt32List;

  function Keep(const From, NewPos: TVector3; const Around: Boolean = False): TVector3;
  begin
    Result := Game.KeepOffPlayer(A.Model, A.Monster, Feet + From, Feet + NewPos, Around, Goal) - Feet;
  end;

begin
  Was := A.Model.Holder.Translation;
  Feet := CgeToD3(Game.PlayerFeet);
  Goal := Feet + Vector3(-200, 0, 0);
  Phys := Game.PlayerPhysics;
  Check(Game.BodyBox(A.Model, A.Monster, Lo, Hi), 'it has a box');
  CheckVec3(Vector3(-16, -16, 0), Lo, 'its box''s low corner');
  CheckVec3(Vector3(16, 16, 72), Hi, 'its box''s high corner');
  CheckNear(16, A.Monster.Radius, 'as wide as its size key');
  CheckNear(72, A.Monster.Height, 'and as high');
  Check(Game.AasFor(A.Model) = Game.Aas, 'its AAS');
  A.Model.Entity.SetValue('use_aas', 'aas96');
  Check(Game.AasFor(A.Model) = Game.Aas, 'the small one when the map has none for it');
  A.Model.Entity.SetValue('use_aas', 'aas48');
  if Game.Aas <> nil then
  begin
    Check(Game.Aas.OriginAreaNum(Vector3(-250, 0, 0)) = 0, 'too near the wall for the AAS');
    Check(Game.ReachableArea(Game.Aas, Vector3(-250, 0, 0), 48) = 1, 'the area near it');
  end;
  { a locked door closes the area in its doorway }
  if Game.Aas <> nil then
  begin
    I := Game.Aas.Areas[2].Contents;
    Game.Aas.Areas[2].Contents := AREACONTENTS_CLUSTERPORTAL;
    CheckNear(-24, Game.Aas.BoxMin.X, 'the box of the AAS');
    CheckNear(82, Game.Aas.BoxMax.Z, 'and its height');
    Door := nil;
    for M in Game.Movers do
      if M.Brush.Entity.Name = 'door_1' then
        Door := M;
    Check((Door <> nil) and (Door.State = dsClosed) and not Door.Locked, 'door_1 is shut');
    if Door <> nil then
    begin
      Route := Default(TD3Route);
      P := Game.RouteWaypoint(Route, Vector3(0, 0, 0), Vector3(420, -250, 0), A.Model, 16);
      Check(Route.Found and not Route.ClosedOff, 'a way through the shut door');
      Door.Locked := True;
      Game.UpdateDoorAreas(Door);
      Check(Game.Aas.Areas[2].Closed and not Game.Aas.Areas[1].Closed and not Game.Aas.Areas[3].Closed,
        'locked: only the doorway''s area is closed');
      P := Game.RouteWaypoint(Route, Vector3(0, 0, 0), Vector3(420, -250, 0), A.Model, 16);
      Check(not Route.Found and Route.ClosedOff, 'no way now');
      Check(Game.Aas.FindPath(1, 3, WalkingTravelFlags, Path, True), 'but through it');
      Door.Locked := False;
      Game.UpdateDoorAreas(Door);
      P := Game.RouteWaypoint(Route, Vector3(0, 0, 0), Vector3(420, -250, 0), A.Model, 16);
      Check(Route.Found and not Route.ClosedOff, 'unlocked: again a way');
    end;
    Game.Aas.Areas[2].Contents := I;
    { an area nobody walks to isn't one to start from }
    I := Game.Aas.Areas[2].Flags;
    Check((I and AREA_REACHABLE_WALK) <> 0, 'the doorway is walked to');
    Game.Aas.Areas[2].Flags := I and not AREA_REACHABLE_WALK;
    Check(Game.ReachableArea(Game.Aas, Vector3(240, 0, 0), 48) = 1, 'the near one that is');
    Game.Aas.Areas[2].Flags := I;
    Check(Game.ReachableArea(Game.Aas, Vector3(240, 0, 0), 48) = 2, 'itself again');
  end;
  { room A's west wall (x -256): its box stops 16.25 before it }
  Check(Game.MonsterStep(A.Model, A.Monster, Vector3(-200, 20, 0), Vector3(-80, 0, 0), False, P, Straight),
    'it moves as a box');
  CheckNear(-239.75, P.X, 'to the wall', 0.05);
  Check(Straight, 'blocked there');
  Check(Game.MonsterStep(A.Model, A.Monster, Vector3(-200, 20, 100), Vector3(8, 0, 0), False, P, Straight),
    'in the air');
  CheckVec3(Vector3(-200, 20, 0.25), P, 'it falls straight down');
  Check(Game.MonsterStep(A.Model, A.Monster, P, Vector3(8, 0, 0), False, P, Straight), 'then');
  CheckVec3(Vector3(-192, 20, 0.25), P, 'it walks');
  { a brush entity whose clip model is only player clip blocks no monster }
  Brush := Game.Map.FindBrush('crate_1');
  Cm := Game.Map.Collision.FindModel('crate_1');
  Check((Brush <> nil) and (Cm <> nil), 'crate_1 has a clip model');
  Check(not Cm.MonstersDiffer and not Brush.Scene.OwnMonsterClip, 'solid to all');
  Game.MonsterStep(A.Model, A.Monster, Vector3(60, -160, 0.25), Vector3(60, 0, 0), False, P, Straight);
  Check(P.X < 100, 'the crate stops it');
  ClipMaterial := Cm.Polygons[0].Material;
  Cm.Polygons[0].Material := 'textures/common/clip';
  Check(Cm.MonstersDiffer, 'player clip differs');
  Cm.Polygons[0].Material := ClipMaterial;
  Brush.Scene.OwnMonsterClip := True;
  { the crate on top of it, in the way of its 72 high box }
  Game.Map.FindBrush('crate_2').Scene.OwnMonsterClip := True;
  Game.MonsterStep(A.Model, A.Monster, Vector3(60, -160, 0.25), Vector3(60, 0, 0), False, P, Straight);
  Check(not Straight, 'player clip doesn''t');
  CheckNear(120, P.X, 'it walks through', 0.05);
  Cm.PlayerTriangles(ClipCoords, ClipIndexes, True);
  Brush.Scene.SetMonsterClip(ClipCoords, ClipIndexes);
  FreeAndNil(ClipCoords);
  FreeAndNil(ClipIndexes);
  Game.MonsterStep(A.Model, A.Monster, Vector3(60, -160, 0.25), Vector3(60, 0, 0), False, P, Straight);
  Check(P.X < 100, 'its own triangles do');
  Brush.Scene.OwnMonsterClip := False;
  Game.Map.FindBrush('crate_2').Scene.OwnMonsterClip := False;
  P := Keep(Vector3(60, 0, 0), Vector3(10, 0, 0));
  CheckVec3(Vector3(10, 0, 0), P, 'without the player''s physics nothing is kept off');

  Game.PlayerByPhysics := True;
  try
    { the player walks into it: 16 + 16 and the quarter unit between them }
    A.Model.Holder.Translation := D3ToCge(Feet + Vector3(80, 0, 0));
    Phys.Reset(Feet + Vector3(0, 0, 0.25));
    P := Phys.StepTo(Feet + Vector3(0, 0, 0.25), Vector3(60, 0, 0)) - Feet;
    CheckNear(47.75, P.X, 'the monster stops the player', 0.02);
    A.Model.NonSolid := True;
    Phys.Invalidate;
    P := Phys.StepTo(Feet + Vector3(0, 0, 0.25), Vector3(60, 0, 0)) - Feet;
    CheckNear(60, P.X, 'not one that became non solid', 0.02);
    A.Model.NonSolid := False;
    A.Model.Holder.Exists := False;
    Phys.Invalidate;
    P := Phys.StepTo(Feet + Vector3(0, 0, 0.25), Vector3(60, 0, 0)) - Feet;
    CheckNear(60, P.X, 'nor a hidden one', 0.02);
    A.Model.Holder.Exists := True;
    { in one another: out, not further in, and not up onto it }
    A.Model.Holder.Translation := D3ToCge(Feet + Vector3(30, 0, -60));
    Check(Game.BodyInPlayer(A.Model, A.Monster), 'it is in the player');
    Phys.Reset(Feet + Vector3(0, 0, 0.25));
    Phys.RiseOutOfFloor;
    CheckNear(Feet.Z + 0.25, Phys.Origin.Z, 'a body is no floor to rise onto', 0.02);
    A.Model.Holder.Translation := D3ToCge(Feet + Vector3(30, 0, 0));
    Phys.Invalidate;
    P := Phys.StepTo(Feet + Vector3(0, 0, 0.25), Vector3(10, 0, 0)) - Feet;
    CheckNear(0, P.X, 'not further into it', 0.02);
    P := Phys.StepTo(Feet + Vector3(0, 0, 0.25), Vector3(-10, 0, 0)) - Feet;
    CheckNear(-10, P.X, 'out of it', 0.02);

    { the bot's way around it }
    A.Model.Holder.Translation := D3ToCge(Feet + Vector3(60, 10, 0));
    Check(Game.BodyAt(Feet + Vector3(40, 0, 0), 0), 'no room where it stands');
    Check(not Game.BodyAt(Feet + Vector3(20, 0, 0), 0), 'room before it');
    Check(Game.BodyDetour(Feet, Feet + Vector3(130, 0, 0), Way, Who), 'a way around it');
    CheckEquals('blob_scripted_1', Who, 'who stands there');
    CheckEquals(4, Length(Way), 'past two of its corners');
    if Length(Way) = 4 then
    begin
      CheckVec3(Vector3(24, -26, 0), Way[1] - Feet, 'the nearer side first');
      CheckVec3(Vector3(96, -26, 0), Way[2] - Feet, 'then past it');
    end;
    Check(not Game.BodyDetour(Feet, Feet + Vector3(-100, 0, 0), Way, Who), 'nothing in the way back');
    A.Model.Holder.Translation := D3ToCge(Feet + Vector3(30, 0, 0));

    { it walks into the player }
    P := Keep(Vector3(60, 0, 0), Vector3(20, 0, 0));
    CheckVec3(Vector3(32.25, 0, 0), P, 'the player stops the monster');
    P := Keep(Vector3(60, 0, 0), Vector3(-100, 0, 0));
    CheckVec3(Vector3(32.25, 0, 0), P, 'a slow frame''s step too');
    P := Keep(Vector3(60, 0, 0), Vector3(20, 10, 0));
    CheckVec3(Vector3(32.25, 10, 0), P, 'it slides along him');
    P := Keep(Vector3(60, 50, 0), Vector3(-60, 50, 0));
    CheckVec3(Vector3(-60, 50, 0), P, 'it passes beside him');
    P := Keep(Vector3(60, 0, 80), Vector3(-60, 0, 80));
    CheckVec3(Vector3(-60, 0, 80), P, 'it flies over him');
    P := Keep(Vector3(20, 0, 0), Vector3(10, 0, 0));
    CheckVec3(Vector3(20, 0, 0), P, 'in him, not further in');
    P := Keep(Vector3(20, 0, 0), Vector3(30, 0, 0));
    CheckVec3(Vector3(30, 0, 0), P, 'in him, out');
    { a character walking past goes around him }
    P := Vector3(60, 0, 0);
    for I := 1 to 80 do
      P := Keep(P, P + (Goal - Feet - P).Normalize * 5, True);
    Check(P.X < -150, 'a character goes around him');
  finally
    Game.PlayerByPhysics := False;
    A.Model.Holder.Translation := Was;
    Phys.Invalidate;
  end;
end;

procedure TestAasChase;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  M: TD3Monster;
  A: TD3Actor;
  I: Integer;
  Eye, Pos, WP: TVector3;
  Route: TD3Route;
  RemoveMe: TRemoveType;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for AAS routes');
    Game := TD3Game.Create(Map);
    { the route, not dormancy: the door closes behind the player, and
      behind a closed door it would be dormant 3 s later, like in Doom 3 }
    Game.DormantConnected := False;
    Game.Spawn;
    Check(Game.Aas <> nil, 'the game loads maps/testmap.aas48');
    if Game.Aas = nil then
      Exit;
    { the waypoints: down the stairs, then through the doorway }
    FillChar(Route, SizeOf(Route), 0);
    WP := Game.RouteWaypoint(Route, Vector3(840, 300, 96), Vector3(-100, -200, 0));
    CheckNear(695.5, WP.X, 'from the balcony: the stairs first');
    FillChar(Route, SizeOf(Route), 0);
    WP := Game.RouteWaypoint(Route, Vector3(400, 300, 0), Vector3(-100, -200, 0));
    CheckNear(295.5, WP.X, 'from room B: to the doorway');
    CheckNear(0, WP.Y, 'the doorway''s middle');
    FillChar(Route, SizeOf(Route), 0);
    WP := Game.RouteWaypoint(Route, Vector3(-100, 100, 0), Vector3(-100, -200, 0));
    CheckNear(-200, WP.Y, 'the same area: straight to the goal');

    { blob_scripted_1 sees the player in room B, then chases it into room
      A, out of line with the doorway: only the route gets it there }
    A := nil;
    for M in Game.Monsters do
      if M.Actor = nil then
        M.Dormant := True
      else
      if M.Model.Entity.Name = 'blob_scripted_1' then
        A := M.Actor;
    Check(A <> nil, 'blob_scripted_1 runs its script');
    if A = nil then
      Exit;
    Game.God := True;
    Eye := D3ToCge(Vector3(760, 300, 96)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 1 to 10 do
    begin
      Game.Update(0.1, Eye);
      RemoveMe := rtNone;
      Map.Update(0.1, RemoveMe);
    end;
    Check(A.HasEnemy, 'it saw the player');
    TestBodies(Game, A);
    Eye := D3ToCge(Vector3(-100, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 1 to 300 do
    begin
      Game.Update(0.1, Eye);
      RemoveMe := rtNone;
      Map.Update(0.1, RemoveMe);
    end;
    Pos := CgeToD3(A.Model.Holder.Translation);
    Check(Pos.X < 232, Format('it went through the doorway into room A (at %s)', [Pos.ToString]));
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestProjectiles;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  M: TD3Monster;
  I: Integer;
  Eye: TVector3;
  SawFlying: Boolean;
  RemoveMe: TRemoveType;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for projectiles');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    for M in Game.Monsters do
      if M.Actor = nil then
        M.Dormant := True;
    { the player on room B's floor, below the balcony: out of melee reach }
    Eye := D3ToCge(Vector3(560, 300, 0)) + Vector3(0, PlayerEyeHeight, 0);
    SawFlying := False;
    for I := 1 to 40 do
    begin
      Game.Update(0.1, Eye);
      RemoveMe := rtNone;
      Map.Update(0.1, RemoveMe);
      if (Game.Projectiles.Count > 0) and (Game.Projectiles[0].Visual <> nil) then
        SawFlying := True;
    end;
    Check(Game.ProjectilesLaunched > 0, 'the range anim''s launch_missile fired a projectile');
    Check(SawFlying, 'a glowing projectile flew (light_color: a visible ball)');
    Check(Game.Health < 100, Format('a projectile hit the player (health %d)', [Game.Health]));
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestRangedAttacks;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A, Ranged: TD3Actor;
  P: TD3Projectile;
  M: TD3Monster;
  I, Launched, Health: Integer;
  Eye, ToPlayer, Dir: TVector3;
  DotBefore: Single;
  SawHeld, SawGuided, Bounced: Boolean;
  RemoveMe: TRemoveType;
  YawToPlayer, Delta: Single;

  procedure Step(const Seconds: Single);
  begin
    Game.Update(Seconds, Eye);
    RemoveMe := rtNone;
    Map.Update(Seconds, RemoveMe);
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for ranged attacks');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Ranged := nil;
    for A in Game.Actors do
      if A.Model.Entity.Name = 'blob_ranged_1' then
        Ranged := A
      else
        A.Thinking := False;
    Check(Ranged <> nil, 'blob_ranged_1 runs its script (monster_test_ranged derives from monster_test)');
    if Ranged = nil then
      Exit;
    for M in Game.Monsters do
      if M.Actor = nil then
        M.Dormant := True;
    { the player in room B, in sight of it, out of melee reach }
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 1 to 10 do
      Step(0.1);
    CheckEquals(0, Game.ProjectilesLaunched, 'blob_ranged_1 waits until activated');

    { activated: the throw anim's create_missile holds a ball in its hand,
      launch_missile throws it; 2 s later attackMissile throws another }
    Game.Activate(Game.FindEntity('blob_ranged_1'));
    SawHeld := False;
    SawGuided := False;
    for I := 1 to 50 do
    begin
      Step(0.1);
      for P in Game.Projectiles do
      begin
        if P.HeldBy = Ranged then
          SawHeld := True;
        if P.Guided and (P.HeldBy = nil) then
          SawGuided := True;
      end;
    end;
    Check(SawHeld, 'create_missile: a ball held in its hand before the throw');
    Check(SawGuided, 'a homing ball (idGuidedProjectile) flew');
    Check(Game.ProjectilesLaunched >= 2, Format('the anim and attackMissile both threw (%d)', [Game.ProjectilesLaunched]));
    Check(Game.Health < 100, Format('a homing ball hit the player (health %d)', [Game.Health]));
    Ranged.Thinking := False;
    for I := 1 to 30 do
      Step(0.1);

    { a homing ball launched away from the player turns towards it }
    Health := Game.Health;
    P := Game.SpawnProjectile('projectile_test_guided', 'test', D3ToCge(Vector3(420, -100, 60)),
      D3ToCge(Vector3(0, 300, 0)));
    Check((P <> nil) and P.Guided, 'projectile_test_guided is guided');
    if P <> nil then
    begin
      P.SeeksPlayer := True;
      DotBefore := TVector3.DotProduct(P.Velocity.Normalize, (Eye - P.Position).Normalize);
      Step(0.05);
      Step(0.05);
      Step(0.05);
      if Game.Projectiles.IndexOf(P) >= 0 then
      begin
        ToPlayer := (Eye - Vector3(0, 12, 0) - P.Position).Normalize;
        Dir := P.Velocity.Normalize;
        Check(TVector3.DotProduct(Dir, ToPlayer) > DotBefore + 0.1, 'the homing ball turns towards the player');
        { turn_max 240 degrees a second: 36 degrees in 0.15 s }
        CheckNear(36, RadToDeg(ArcCos(EnsureRange(TVector3.DotProduct(Dir, D3ToCge(Vector3(0, 1, 0))), -1, 1))),
          'the homing ball turned by turn_max', 1);
        CheckNear(300, P.Velocity.Length, 'the homing ball keeps its speed', 0.5);
      end;
      for I := 1 to 40 do
        Step(0.05);
      Check(Game.Health < Health, 'the homing ball came back and hit the player');
    end;

    { a grenade (detonate_on_world 0) bounces off the floor and explodes
      when its fuse ends, with its splash }
    Health := Game.Health;
    P := Game.SpawnProjectile('projectile_test_grenade', 'test', D3ToCge(Vector3(440, -250, 30)),
      D3ToCge(Vector3(0, 0, -200)));
    Check((P <> nil) and not P.DetonateOnWorld and (P.Bounce = 0.5), 'projectile_test_grenade bounces');
    Bounced := False;
    if P <> nil then
      for I := 1 to 10 do
      begin
        Step(0.05);
        if (Game.Projectiles.IndexOf(P) >= 0) and (P.Velocity.Y > 0) then
          Bounced := True;
      end;
    Check(Bounced, 'the grenade bounced up off the floor');
    Check((P <> nil) and (Game.Projectiles.IndexOf(P) >= 0), 'the grenade is still there after bouncing');
    for I := 1 to 25 do
      Step(0.05);
    CheckEquals(0, Game.Projectiles.Count, 'the grenade exploded when its fuse ended');
    Check(Game.Health < Health, Format('the grenade''s splash hurt the player (%d -> %d)', [Health, Game.Health]));

    { launch_missile keeps the yaw within attack_cone (70) of its facing:
      the player behind it }
    Ranged.Yaw := 90;
    Ranged.HasEnemy := True;
    P := Game.LaunchMissile(Ranged, 'body', True, False, TVector3.Zero, True);
    Check(P <> nil, 'LaunchMissile');
    if P <> nil then
    begin
      Dir := CgeToD3(P.Velocity);
      YawToPlayer := RadToDeg(ArcTan2(Dir.Y, Dir.X));
      Delta := YawToPlayer - 90;
      Delta := Delta - 360 * Floor((Delta + 180) / 360);
      Check(Abs(Delta) <= 70.5, Format('a missile at the player behind it stays in the attack cone (%.1f)', [Delta]));
    end;
    { createMissile then launchMissile (script events): the held one goes }
    Launched := Game.ProjectilesLaunched;
    P := Game.CreateMissile(Ranged, 'body');
    Check((P <> nil) and (P.HeldBy = Ranged) and (Ranged.Missile = P), 'createMissile holds a missile');
    Check(Game.LaunchMissileFrom(Ranged, CgeToD3(Ranged.Model.Holder.Translation) + Vector3(0, 0, 40),
      Vector3(0, 90, 0)) = P, 'launchMissile throws the held missile');
    Check((P <> nil) and (P.HeldBy = nil) and (Ranged.Missile = nil), 'launched, it is no longer held');
    if P <> nil then
      CheckVec3(Vector3(0, 300, 0), CgeToD3(P.Velocity), 'launchMissile along the angles (yaw 90 = +y)');
    CheckEquals(Launched + 1, Game.ProjectilesLaunched, 'one missile launched');

    { a multiframe attack (attack_begin, chargeAttack) hurts the player it
      touches once (idAI::DirectDamage ends it) }
    Ranged.Thinking := True;
    Ranged.Attack := 'damage_test_charge';
    Eye := Ranged.Model.Holder.Translation + D3ToCge(Vector3(40, 0, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Health := Game.Health;
    Step(0.05);
    CheckEquals(Health - 9, Game.Health, 'the charge hit the player it touched (damage_test_charge)');
    CheckEquals('', Ranged.Attack, 'the hit ended the attack');
    Step(0.05);
    CheckEquals(Health - 9, Game.Health, 'one hit per attack');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestFlying;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A, Flyer: TD3Actor;
  M: TD3Monster;
  I, Health: Integer;
  Eye, Start, Pos: TVector3;
  SawCharge, Leaned: Boolean;
  RemoveMe: TRemoveType;
  MaxSpeed: Single;

  procedure Step(const Seconds: Single);
  begin
    Game.Update(Seconds, Eye);
    RemoveMe := rtNone;
    Map.Update(Seconds, RemoveMe);
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for flying');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Flyer := nil;
    for A in Game.Actors do
      if A.Model.Entity.Name = 'blob_flyer_1' then
        Flyer := A
      else
        A.Thinking := False;
    for M in Game.Monsters do
      if M.Actor = nil then
        M.Dormant := True;
    Check(Flyer <> nil, 'blob_flyer_1 runs its script');
    if Flyer = nil then
      Exit;
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Start := CgeToD3(Flyer.Model.Holder.Translation);
    for I := 1 to 5 do
      Step(0.1);
    CheckEquals(MoveTypeFly, Flyer.MoveType, 'init: setMoveType( MOVETYPE_FLY )');
    Pos := CgeToD3(Flyer.Model.Holder.Translation);
    Check((Pos - Start).Length < 20, Format('it hovers (bobbing) where it is until activated (%.1f away)',
      [(Pos - Start).Length]));

    { activated: it rises to the player's eyes plus fly_offset (68 + 10)
      and flies at it, leaning into its turns }
    Game.Activate(Game.FindEntity('blob_flyer_1'));
    MaxSpeed := 0;
    Leaned := False;
    for I := 1 to 15 do
    begin
      Step(0.1);
      MaxSpeed := Max(MaxSpeed, Flyer.Velocity.Length);
      if (Abs(Flyer.FlyRoll) > 0.5) or (Abs(Flyer.FlyPitch) > 0.5) then
        Leaned := True;
    end;
    Pos := CgeToD3(Flyer.Model.Holder.Translation);
    Check(Pos.Z > Start.Z + 40, Format('it flew up (z %.1f)', [Pos.Z]));
    Check(Sqrt(Sqr(Pos.X - 420) + Sqr(Pos.Y + 250)) < Sqrt(Sqr(Start.X - 420) + Sqr(Start.Y + 250)) - 50,
      'it flew towards the player');
    Check(MaxSpeed <= 150.5, Format('no faster than fly_speed (%.1f)', [MaxSpeed]));
    Check(Leaned, 'it leans (fly_pitch / fly_roll)');

    { near the player it charges: straight on, hurting once }
    Health := Game.Health;
    SawCharge := False;
    for I := 1 to 60 do
    begin
      Step(0.05);
      if Flyer.MoveDirect then
        SawCharge := True;
    end;
    Check(SawCharge, 'chargeAttack flies straight on (MoveDirect)');
    Check(Game.Health < Health, Format('the charge hurt the player (%d -> %d)', [Health, Game.Health]));
    Check((Health - Game.Health) mod 9 = 0, 'by damage_test_charge (9 per charge)');

    { hovering with an enemy (no move): it keeps to the player's eyes plus
      fly_offset (idAI::AdjustFlyHeight) }
    Flyer.MoveDirect := False;
    for I := 1 to 120 do
    begin
      Flyer.Moving := False;
      Flyer.Main.State := tsDone;
      Step(0.05);
    end;
    Pos := CgeToD3(Flyer.Model.Holder.Translation);
    CheckNear(PlayerEyeHeight + 10, Pos.Z, 'hovering at the player''s eyes plus fly_offset', 12);

    { killed in the air, it falls to the floor (without its ragdoll: the
      ragdoll is TestMonsterRagdoll's) }
    Game.RagdollEnabled := False;
    Game.KillActor(Flyer);
    for I := 1 to 20 do
      Step(0.05);
    CheckEquals(MoveTypeDead, Flyer.MoveType, 'dead: MOVETYPE_DEAD');
    Check(not Flyer.Monster.Falling, 'it landed');
    CheckNear(0, CgeToD3(Flyer.Model.Holder.Translation).Z, 'on room B''s floor', 1);
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestDodgesAndCombatNodes;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A, Dodger: TD3Actor;
  M: TD3Monster;
  Node: TD3CombatNode;
  I: Integer;
  Eye, Feet, Pos, NodePos, Before: TVector3;
  Reached, Dodged, Walked: Boolean;
  RemoveMe: TRemoveType;
  Moved: Single;

  procedure Step(const Seconds: Single);
  begin
    Game.Update(Seconds, Eye);
    RemoveMe := rtNone;
    Map.Update(Seconds, RemoveMe);
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for dodges');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Dodger := nil;
    for A in Game.Actors do
      if A.Model.Entity.Name = 'blob_dodger_1' then
        Dodger := A
      else
        A.Thinking := False;
    for M in Game.Monsters do
      if M.Actor = nil then
        M.Dormant := True;
    Check(Dodger <> nil, 'blob_dodger_1 runs its script');
    CheckEquals(1, Game.CombatNodes.Count, 'one combat node (ai_attackcone, spawnclass idCombatNode)');
    if (Dodger = nil) or (Game.CombatNodes.Count <> 1) then
      Exit;
    Node := Game.CombatNodes[0];
    Feet := Vector3(420, -250, 0);
    Eye := D3ToCge(Feet) + Vector3(0, PlayerEyeHeight, 0);
    { the cone: facing west (angle 180), up to 600 along it, 150 degrees }
    Check(Node.PlayerInView(Feet), 'the player in room B is in the node''s cone');
    Check(not Node.PlayerInView(Vector3(900, 100, 0)), 'behind the node: not in its cone');
    Check(not Node.PlayerInView(Vector3(650, -250, 0)), 'beside the node (behind its facing): not in its cone');
    Check(not Node.PlayerInView(Vector3(420, -250, 400)), 'above its height: not in its cone');
    CheckVec3(Vector3(0, 64, 0), Dodger.Model.Instance.AnimMovementDelta('evade_left'),
      'evade_left moves 64 to the left (model space)');

    { activated: it goes to the node (closer than the player, the player
      in its cone), marks it used (use_once: off), then dodges }
    NodePos := Node.Entity.Origin;
    Game.Activate(Game.FindEntity('blob_dodger_1'));
    Reached := False;
    for I := 1 to 120 do
    begin
      Step(0.1);
      if Node.Disabled then
      begin
        Reached := True;
        Break;
      end;
    end;
    Check(Reached, 'it reached its combat node and marked it used (use_once)');
    Pos := CgeToD3(Dodger.Model.Holder.Translation);
    Check(Sqrt(Sqr(Pos.X - NodePos.X) + Sqr(Pos.Y - NodePos.Y)) < 40,
      Format('at the combat node (%.0f %.0f)', [Pos.X, Pos.Y]));
    Before := Pos;
    Dodged := False;
    Walked := False;
    Moved := 0;
    for I := 1 to 30 do
    begin
      Step(0.1);
      if Dodger.Moving then
        Walked := True;
      Pos := CgeToD3(Dodger.Model.Holder.Translation);
      Moved := Max(Moved, (Pos - Before).Length);
      if Dodger.Channels[1].AnimName = 'evade_left' then
        Dodged := True;
    end;
    Check(Dodged, 'it played evade_left (testAnimMove found room)');
    Check(not Walked, 'a dodge is the anim''s move, not a walk');
    Check((Moved > 40) and (Moved < 140), Format('the evade anim moved it sideways (%.1f)', [Moved]));
    CheckNear(0, Pos.Z - Before.Z, 'on the floor', 1);

    { no room: a wall to its left }
    Dodger.Thinking := False;
    Dodger.Model.Holder.Translation := D3ToCge(Vector3(560, 320, 0));
    Check(not Game.AnimMoveClear(Dodger, 'evade_left', 0), 'testAnimMove: the north wall is to its left');
    Check(Game.AnimMoveClear(Dodger, 'evade_left', 180), 'testAnimMove: room to its left facing west');
    Check(not Game.AnimMoveClear(Dodger, 'no_such_anim', 0), 'testAnimMove: no such anim');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestFlyingRouteAndThrows;
var
  Lean: Single;
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A, Flyer, Thrower: TD3Actor;
  M: TD3Monster;
  Mov, Other: TD3Moveable;
  StartRotation: TVector4;
  I, Health: Integer;
  Eye, Pos, Waypoint, Start, Allowed: TVector3;
  Route: TD3Route;
  RemoveMe: TRemoveType;
  InRoomA, Bounced: Boolean;
  MaxZ: Single;

  procedure Step(const Seconds: Single);
  begin
    Game.Update(Seconds, Eye);
    RemoveMe := rtNone;
    Map.Update(Seconds, RemoveMe);
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for flying routes and throws');
    Game := TD3Game.Create(Map);
    Game.DormantConnected := False;
    Game.Spawn;
    Flyer := nil;
    Thrower := nil;
    for A in Game.Actors do
      if A.Model.Entity.Name = 'blob_flyer_1' then
        Flyer := A
      else
      if A.Model.Entity.Name = 'blob_thrower_1' then
        Thrower := A
      else
        A.Thinking := False;
    for M in Game.Monsters do
      if M.Actor = nil then
        M.Dormant := True;
    Check((Flyer <> nil) and (Thrower <> nil), 'blob_flyer_1 and blob_thrower_1 run their scripts');
    if (Flyer = nil) or (Thrower = nil) then
      Exit;

    { the flying route (idAASLocal::FlyPathToGoal): from room B to room A,
      the wall between them is in the way: first the doorway }
    Check(not Game.FlyPathClear(Vector3(620, -100, 60), Vector3(-100, -200, 0), 16, 72),
      'no straight flight through the wall between the rooms');
    Route := Default(TD3Route);
    Waypoint := Game.FlyRouteWaypoint(Route, Vector3(620, -100, 60), Vector3(-100, -200, 0), 16, 72);
    Check(Route.Found and Route.Fly, 'a flying AAS route from room B to room A');
    Check((Waypoint.X > 150) and (Waypoint.X < 320) and (Abs(Waypoint.Y) < 60),
      Format('it heads for the doorway first (%s)', [Waypoint.ToString]));
    Waypoint := Game.FlyRouteWaypoint(Route, Vector3(620, -100, 60), Vector3(420, -250, 0), 16, 72);
    CheckVec3(Vector3(420, -250, 0), Waypoint, 'in the same area: straight to the goal');

    { the flyer follows it into room A (the door opens for it) }
    Eye := D3ToCge(Vector3(-100, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Activate(Game.FindEntity('blob_flyer_1'));
    InRoomA := False;
    for I := 1 to 300 do
    begin
      Step(0.1);
      if CgeToD3(Flyer.Model.Holder.Translation).X < 240 then
      begin
        InRoomA := True;
        Break;
      end;
    end;
    Pos := CgeToD3(Flyer.Model.Holder.Translation);
    Check(InRoomA, Format('the flyer came around the wall into room A (%s)', [Pos.ToString]));
    Flyer.Thinking := False;
    Flyer.Model.Holder.Exists := False;

    { a moveable lies still until something moves it, then falls, bounces
      and rests on the floor }
    CheckEquals(3, Game.Moveables.Count, 'three moveables (moveable_test_barrel, spawnclass idMoveable, and the two exploding barrels)');
    if Game.Moveables.Count <> 3 then
      Exit;
    Mov := Game.Moveables[0];
    Start := Mov.Origin;
    StartRotation := Mov.Brush.Scene.Rotation;
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 1 to 5 do
      Step(0.1);
    Check(Mov.AtRest and TVector3.Equals(Start, Mov.Origin, 0.01), 'the barrel lies still');
    { the player walks into it: it goes along by the step and wakes
      (idPush::ClipTranslationalPush); walking away pushes nothing }
    Eye := D3ToCge(Start + Vector3(-30, 0, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.02);
    CheckNear(0, Game.PlayerPushMoveables(D3ToCge(Vector3(-5, 0, 0)), 1 / 60), 'walking away from the barrel pushes nothing', 0.01);
    CheckNear(Mov.Mass, Game.PlayerPushMoveables(D3ToCge(Vector3(5, 0, 0)), 1 / 60), 'walking into the barrel pushes its mass', 0.01);
    CheckNear(Start.X + 5, Mov.Origin.X, 'the barrel goes along by the step', 0.01);
    Check(not Mov.AtRest, 'the pushed barrel is awake');
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 1 to 20 do
      Step(0.05);
    Check(Mov.AtRest, 'the pushed barrel rests again');
    CheckNear(Start.Z, Mov.Origin.Z, 'upright on the floor', 1);
    Start := Mov.Origin;
    { under the player's feet it is a floor: its scene collides meanwhile }
    Eye := D3ToCge(Start + Vector3(10, 0, 44)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.02);
    Check(Mov.StoodOn and Mov.Brush.Scene.Collides, 'a barrel under the feet is stood on');
    Check(Game.StoodMoveableTop(MaxZ), 'the game knows its top');
    CheckNear(Start.Z + 44, MaxZ, 'the barrel''s top', 0.5);
    CheckNear(0, Game.PlayerPushMoveables(D3ToCge(Vector3(-5, 0, 0)), 1 / 60), 'the barrel stood on is not pushed', 0.01);
    Eye := D3ToCge(Start + Vector3(10, 0, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.02);
    Check(not Mov.StoodOn and not Mov.Brush.Scene.Collides, 'beside the body it is not a floor');
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.02);
    Mov.Brush.Scene.Translation := Mov.Brush.Scene.Translation + D3ToCge(Start - Mov.Origin);
    { against room B's west wall it can't go on: it stops the player's move
      into it, the move along its side goes on }
    Mov.Brush.Scene.Translation := Mov.Brush.Scene.Translation + D3ToCge(Vector3(290, 80, 0) - Mov.Origin);
    Eye := D3ToCge(Vector3(330, 80, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.02);
    Game.PlayerPushMoveables(D3ToCge(Vector3(-5, 0, 0)), 1 / 60, Allowed);
    CheckNear(0, Allowed.Length, 'a barrel against a wall stops the player', 0.6);
    CheckNear(290, Mov.Origin.X, 'the barrel stays at the wall', 0.6);
    Game.PlayerPushMoveables(D3ToCge(Vector3(-5, 4, 0)), 1 / 60, Allowed);
    CheckNear(-4, Allowed.Z, 'the move along the barrel''s side goes on', 0.01);
    Check(Abs(Allowed.X) < 0.6, 'not the move into it');
    Game.PlayerPushMoveables(D3ToCge(Vector3(5, 0, 0)), 1 / 60, Allowed);
    CheckNear(5, Allowed.X, 'walking away from it is free', 0.01);
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    { moveables hit each other: thrown along the balcony's shelf it knocks
      barrel_exp_2 on, which knocks barrel_exp_1 on }
    Game.SetEntityOrigin('moveable_barrel_1', Vector3(880, 60, 96));
    for I := 1 to 20 do
      Step(0.05);
    Game.PushMoveable('moveable_barrel_1', Vector3(0, -500, 120), TVector3.Zero);
    for I := 1 to 80 do
      Step(0.05);
    Check(Mov.Origin.Y > -5, 'the thrown barrel stops at the one it hits');
    for Other in Game.Moveables do
      if Other.Brush.Entity.Name = 'barrel_exp_2' then
        Check(Other.Origin.Y < -25, 'the barrel it hits goes on')
      else
      if Other.Brush.Entity.Name = 'barrel_exp_1' then
        Check(Other.Origin.Y < -62, 'and knocks the next one on');
    { one put on another rests on it, and falls when that one goes }
    Game.SetEntityOrigin('barrel_exp_1', Vector3(880, -60, 96));
    Game.SetEntityOrigin('barrel_exp_2', Vector3(880, -20, 96));
    Game.SetEntityOrigin('moveable_barrel_1', Vector3(880, -20, 180));
    for I := 1 to 40 do
      Step(0.05);
    Check(Mov.AtRest, 'a barrel dropped on another rests');
    CheckNear(140, Mov.Origin.Z, 'on top of it', 1);
    Game.SetEntityOrigin('barrel_exp_2', Vector3(880, 40, 96));
    for I := 1 to 40 do
      Step(0.05);
    CheckNear(96, Mov.Origin.Z, 'and falls when that one is taken away', 1);
    Game.SetEntityOrigin('barrel_exp_2', Vector3(880, -20, 96));
    Game.SetEntityOrigin('moveable_barrel_1', Start);
    Mov.Brush.Scene.Rotation := StartRotation;
    for I := 1 to 20 do
      Step(0.05);
    Start := Mov.Origin;
    Mov.Velocity := Vector3(0, 0, 400);
    Mov.AtRest := False;
    MaxZ := 0;
    Bounced := False;
    for I := 1 to 60 do
    begin
      Step(0.05);
      MaxZ := Max(MaxZ, Mov.Origin.Z);
      if (I > 10) and (Mov.Velocity.Z > 0) then
        Bounced := True;
    end;
    Check(MaxZ > 50, Format('pushed up, it rose (%.1f)', [MaxZ]));
    Check(Bounced, 'it bounced on the floor');
    Check(Mov.AtRest, 'it came to rest');
    CheckNear(Start.Z, Mov.Origin.Z, 'on the floor again', 2);

    { thrown hard with long frames (8 FPS) into room B's pillar: it bounces
      and rests on the floor, not in it }
    Eye := D3ToCge(Vector3(-100, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.ThrowMoveable(Mov, Vector3(0, -700, 200));
    for I := 1 to 40 do
      Step(0.12);
    Check(Mov.AtRest, 'the hard-thrown barrel came to rest');
    CheckNear(Start.Z, Mov.Origin.Z, 'on the floor, not in it', 2);
    Check(Mov.Origin.Y > -232 + 18 - 1, Format('stopped by the pillar (y %.1f)', [Mov.Origin.Y]));
    Mov.Brush.Scene.Translation := D3ToCge(Start);
    Mov.CanDamage := False;
    Mov.DamageUntil := 0;
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);

    { the vagary's throw: blob_thrower_1 picks the barrel and throws it at
      the player, its damage on while it flies }
    Health := Game.Health;
    Game.Activate(Game.FindEntity('blob_thrower_1'));
    for I := 1 to 40 do
      Step(0.05);
    Check(not TVector3.Equals(Start, Mov.Origin, 1), 'the barrel was thrown');
    Check(Game.Health < Health, Format('the thrown barrel hit the player (%d -> %d)', [Health, Game.Health]));
    Check(Health - Game.Health <= 12, 'by at most damage_test_moveable (12)');

    { the same throw with 1 s frames (software rendering in CI): the step's
      gravity mustn't bend it under the player }
    Mov.Brush.Scene.Translation := D3ToCge(Start);
    { upright again (the last throw can leave it on its side) }
    Mov.Brush.Scene.Rotation := StartRotation;
    Mov.AngVel := TVector3.Zero;
    Mov.Settling := False;
    Step(1.5);
    Health := Game.Health;
    Game.ThrowMoveable(Mov, Vector3(420 - Start.X, -250 - Start.Y, 0).Normalize * 700 + Vector3(0, 0, 150));
    for I := 1 to 3 do
      Step(1);
    Check(Game.Health < Health, Format('the barrel hits with 1 s frames too (%d -> %d)', [Health, Game.Health]));

    { mars_city2's broken door (moveable_base_3: 128 wide, 4 thick, 128
      high; init_velocity, and init_avelocity 0.75 s later), here only
      turned: it stands until then, then falls flat }
    Mov.Brush.Scene.Translation := D3ToCge(Start);
    Mov.Brush.Scene.Rotation := StartRotation;
    Mov.AngVel := TVector3.Zero;
    Mov.Velocity := TVector3.Zero;
    Mov.Settling := False;
    Mov.HalfSize := Vector3(2, 30, 40);
    Mov.CenterOffset := Vector3(0, 0, 40);
    Mov.UpAxis := 2;
    Mov.Brush.Entity.SetValue('init_velocity', '-100 0 0');
    Mov.Brush.Entity.SetValue('init_avelocity', '0 -5 0');
    Mov.Brush.Entity.SetValue('init_avelocityDelay', '.75');
    Game.Activate(Mov.Brush.Entity);
    CheckVec3(Vector3(-100, 0, 0), Mov.Velocity, 'init_velocity at once');
    Mov.Brush.Entity.SetValue('init_velocity', '0 0 0');
    Game.Activate(Mov.Brush.Entity);
    for I := 1 to 12 do
      Step(0.05);
    Check(Mov.AtRest and (Mov.UpAxis = 2), 'the door stands before its delay');
    CheckNear(40, Mov.WorldHalfSize.Z, 'upright', 0.1);
    for I := 1 to 40 do
      Step(0.05);
    Check(Mov.AtRest, 'the door at rest again');
    CheckNear(2, Mov.WorldHalfSize.Z, 'flat on the floor after init_avelocity', 0.1);
    { standing, a lean of 1 degree comes back up, 5 degrees fall (its center
      is past its edge at 2.9) }
    Mov.Brush.Scene.Rotation := Vector4(0, 0, 1, DegToRad(1));
    Check(Mov.NearestUpAxis(Lean) = 2, 'a small lean: up again');
    Mov.Brush.Scene.Rotation := Vector4(0, 0, 1, DegToRad(5));
    Check(Mov.NearestUpAxis(Lean) mod 3 = 0, 'past its edge: onto its side');
    CheckNear(DegToRad(85), Lean, 'with 85 degrees to go', 0.01);
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestCharacterAnimMove;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A, Stepper: TD3Actor;
  M: TD3Monster;
  I: Integer;
  Eye, Start, Pos: TVector3;
  Walked: Boolean;
  RemoveMe: TRemoveType;

  procedure Step(const Seconds: Single);
  begin
    Game.Update(Seconds, Eye);
    RemoveMe := rtNone;
    Map.Update(Seconds, RemoveMe);
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for a character moving by its anim');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Stepper := nil;
    for A in Game.Actors do
      if A.Model.Entity.Name = 'test_stepper_1' then
        Stepper := A
      else
        A.Thinking := False;
    for M in Game.Monsters do
      M.Dormant := True;
    Check((Stepper <> nil) and (Stepper.Monster = nil), 'test_stepper_1 is a character (no monster)');
    if Stepper = nil then
      Exit;
    CheckNear(16, Game.ActorRadius(Stepper), 'a character''s radius: half its size (32)');
    CheckNear(72, Game.ActorHeight(Stepper), 'a character''s height: its size (72)');
    { in room A with it (behind the closed door it would be dormant) }
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Start := CgeToD3(Stepper.Model.Holder.Translation);
    for I := 1 to 5 do
      Step(0.1);
    CheckVec3(Start, CgeToD3(Stepper.Model.Holder.Translation), 'it stands still until activated');

    { activated: evade_left's origin moves 64 to its left (facing east:
      +y), and it moves with it, without walking }
    Game.Activate(Game.FindEntity('test_stepper_1'));
    Walked := False;
    for I := 1 to 20 do
    begin
      Step(0.1);
      if Stepper.Moving then
        Walked := True;
    end;
    Pos := CgeToD3(Stepper.Model.Holder.Translation);
    Check(not Walked, 'it didn''t walk: its anim moved it');
    CheckVec3(Start + Vector3(0, 64, 0.25), Pos, 'its anim moved it 64 to its left');
    CheckEquals('idle', Stepper.Channels[2].AnimName, 'then it idles');
    for I := 1 to 5 do
      Step(0.1);
    CheckVec3(Start + Vector3(0, 64, 0.25), CgeToD3(Stepper.Model.Holder.Translation), 'and stays there');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestItems;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M: TD3Monster;
  It: TD3Item;
  Eye: TVector3;
  RemoveMe: TRemoveType;

  procedure StandAt(const X, Y: Single);
  begin
    Eye := D3ToCge(Vector3(X, Y, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.1, Eye);
    RemoveMe := rtNone;
    Map.Update(0.1, RemoveMe);
  end;

  function ItemNamed(const AName: String): TD3Item;
  begin
    for Result in Game.Items do
      if Result.Entity.Name = AName then
        Exit;
    Result := nil;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for items');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    for A in Game.Actors do
      A.Thinking := False;
    for M in Game.Monsters do
      M.Dormant := True;

    { the inventory from player_test }
    Check(Game.PlayerDef <> nil, 'the player def (player_test)');
    CheckEquals(100, Game.MaxHealth, 'maxhealth');
    CheckEquals(0, Game.Armor, 'armor of the player def');
    CheckEquals('weapon_test_shotgun', Game.WeaponDefs[2], 'def_weapon2');
    CheckEquals(1, Game.WeaponSlot('weapon_test_pistol'), 'the pistol''s slot');
    CheckEquals(-1, Game.WeaponSlot('weapon_nothing'), 'no slot for unknown weapons');
    Check(Game.HasWeapon(0) and Game.HasWeapon(1) and not Game.HasWeapon(2), 'starts with the "weapon" key''s weapons');
    CheckEquals(24, Game.AmmoCount('ammo_test_bullets'), 'starting ammo');
    CheckEquals(60, Game.MaxAmmo('ammo_test_bullets'), 'max_ammo_test_bullets');
    CheckEquals(-1, Game.Clip[1], 'clips start at -1 (full when first used)');
    CheckEquals(9, Game.Items.Count, 'items spawned');

    { Give, like idPlayer::Give }
    Check(not Game.Give('health', '25'), 'full health takes no health');
    Game.Health := 90;
    Check(Game.Give('health', '25'), 'health given');
    CheckEquals(100, Game.Health, 'up to maxhealth');
    Check(Game.Give('ammo_test_bullets', '100'), 'ammo given');
    CheckEquals(60, Game.AmmoCount('ammo_test_bullets'), 'up to max_ammo');
    Check(not Game.Give('ammo_test_bullets', '10'), 'full ammo takes no more');
    Check(not Game.Give('ammo_none', '10'), 'no ammo without a max_ammo');
    Game.SetAmmo('ammo_test_bullets', 24);

    { touching items }
    StandAt(-40, -210);
    Check(not ItemNamed('item_medkit_1').PickedUp, 'the medkit stays: full health');
    StandAt(0, -150);
    Check(not ItemNamed('item_armor_1').PickedUp, 'not touched from 60 away');
    StandAt(0, -210);
    Check(ItemNamed('item_armor_1').PickedUp, 'armor picked up');
    CheckEquals(25, Game.Armor, 'armor 25');
    Check(ItemNamed('item_armor_1').Brush.Hidden, 'a picked up item is hidden');
    StandAt(40, -210);
    CheckEquals(44, Game.AmmoCount('ammo_test_bullets'), 'a clip: 20 bullets');
    { ui_autoSwitch 0: a new weapon isn't raised }
    Game.AutoSwitch := False;
    StandAt(-80, -210);
    Check(Game.HasWeapon(2), 'the shotgun picked up');
    CheckEquals('', Game.PendingWeaponSelect, 'auto switch off: the shotgun isn''t raised');
    Game.AutoSwitch := True;
    CheckEquals(8, Game.AmmoCount('ammo_test_shells'), 'with its shells');
    CheckEquals(4, Game.Clip[2], 'and 4 in its clip (inv_inclip_)');

    { triggerFirst: not until triggered (here by the key's targets) }
    It := ItemNamed('item_armor_2');
    Check(not It.CanPickUp, 'triggerFirst: can''t be picked up');
    StandAt(80, -210);
    Check(not It.PickedUp, 'touching it does nothing');
    StandAt(-140, -230);
    Check(ItemNamed('item_keycard_1').PickedUp, 'the key picked up within its triggersize');
    CheckEquals(1, Game.Carried.Count, 'carried');
    CheckEquals('Test Keycard', Game.Carried[0], 'by its inv_name');
    CheckEquals(25, Game.Armor, 'a carried item gives nothing else');
    StandAt(-120, -100);
    Check(It.CanPickUp, 'the key''s targets let item_armor_2 be picked up');
    StandAt(80, -210);
    Check(It.PickedUp, 'item_armor_2 picked up');
    CheckEquals(50, Game.Armor, 'armor 50');

    Game.GiveAll;
    CheckEquals(100, Game.Armor, 'give all: maxarmor');
    CheckEquals(24, Game.AmmoCount('ammo_test_shells'), 'give all: max ammo');
    Check(Pos('weapon_test_shotgun (clip 4)', Game.InventoryStatus) > 0, 'inventory status lists the weapons');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestWeapons;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M, Blob: TD3Monster;
  Eye: TVector3;
  RemoveMe: TRemoveType;
  I, Health0, Shots0: Integer;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      RemoveMe := rtNone;
      Map.Update(0.05, RemoveMe);
      T := T + 0.05;
    end;
  end;

  procedure AimAt(const Mon: TD3Monster);
  begin
    Game.PlayerViewDir := (Mon.Center - Eye).Normalize;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for weapons');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    Blob := nil;
    for M in Game.Monsters do
    begin
      M.Dormant := True;
      if M.Model.Entity.Name = 'blob_1' then
        Blob := M;
    end;
    Check(Blob <> nil, 'blob_1');
    if Blob = nil then
      Exit;
    { in room B, facing east (a wall far away) }
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    Step(0.1);
    Check(Game.Weapon <> nil, 'a weapon');
    if Game.Weapon = nil then
      Exit;
    CheckEquals(1, Game.Weapon.Slot, 'the pistol (current_weapon 1)');
    Check(Game.Weapon.Scripted, 'it runs its script (weapon_test_gun)');
    Check(Game.Weapon.View <> nil, 'its view model (model_view)');
    CheckEquals(12, Game.Clip[1], 'a full clip at first');
    Step(0.6);
    CheckEquals('Idle', Game.Weapon.StateName, 'raised, then idle');
    Check(Game.Weapon.Status = wsReady, 'ready (weaponReady)');
    Check(Game.Weapon.Holder.Exists, 'its view model shows');

    { held: a shot every 0.35 s }
    Game.Attack := True;
    Step(1);
    Game.Attack := False;
    Check(Game.Weapon.Shots in [3, 4], Format('3 shots a second while held (%d)', [Game.Weapon.Shots]));
    CheckEquals(12 - Game.Weapon.Shots, Game.Clip[1], 'each takes one from the clip');
    CheckEquals(24 - Game.Weapon.Shots, Game.AmmoCount('ammo_test_bullets'), 'and from the ammo (the clip counts in it)');
    Step(0.5);
    Shots0 := Game.Weapon.Shots;
    Game.AttackOnce;
    Step(0.6);
    CheckEquals(Shots0 + 1, Game.Weapon.Shots, 'AttackOnce: one shot');
    { a long frame gives the weapon's script a turn per game tic: the
      pulse still fires once, the held button as often as in short frames }
    Game.AttackOnce;
    Game.Update(0.45, Eye);
    Map.Update(0.45, RemoveMe);
    Game.Update(0.45, Eye);
    Map.Update(0.45, RemoveMe);
    CheckEquals(Shots0 + 2, Game.Weapon.Shots, 'AttackOnce in a long frame: one shot');

    { reload: the clip fills from the ammo }
    Game.ReloadWeapon;
    Step(0.2);
    CheckEquals('Reload', Game.Weapon.StateName, 'reloading');
    Step(1.2);
    CheckEquals(12, Game.Clip[1], 'reloaded');
    CheckEquals('Idle', Game.Weapon.StateName, 'idle again');

    { a shot at blob_1 hurts it by the bullet's damage }
    Eye := D3ToCge(Vector3(450, -40, 0)) + Vector3(0, PlayerEyeHeight, 0);
    AimAt(Blob);
    Health0 := Blob.Health;
    Game.AttackOnce;
    Step(0.3);
    CheckEquals(Health0 - 14, Blob.Health, 'a bullet: 14 damage');

    { the fists: lower the pistol, raise the fists, punch }
    Game.SelectWeapon(0);
    Step(0.1);
    Check(Game.Weapon.Slot = 1, 'the pistol is lowered first');
    Step(1);
    CheckEquals(0, Game.Weapon.Slot, 'then the fists');
    Step(0.5);
    CheckEquals('Idle', Game.Weapon.StateName, 'fists ready');
    Eye := Blob.Position + D3ToCge(Vector3(-40, 0, 0)) + Vector3(0, PlayerEyeHeight - 10, 0);
    AimAt(Blob);
    Health0 := Blob.Health;
    Game.AttackOnce;
    Step(0.5);
    CheckEquals(Health0 - 20, Blob.Health, 'a punch: 20 damage (melee)');

    { the shotgun: 8 pellets a shot, one shell }
    Game.SelectWeapon(2);
    Check(Game.IdealSlot = 0, 'no shotgun yet');
    Game.Give('weapon', 'weapon_test_shotgun');
    Game.Give('ammo_test_shells', '16');
    Game.SelectWeapon(2);
    Step(1.5);
    CheckEquals(2, Game.Weapon.Slot, 'the shotgun');
    CheckEquals(8, Game.Clip[2], 'its clip filled from the shells');
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    I := Game.Projectiles.Count;
    Game.AttackOnce;
    Step(0.1);
    Step(0.05);
    CheckEquals(15, Game.AmmoCount('ammo_test_shells'), 'one shell a shot');
    CheckEquals(7, Game.Clip[2], 'clip 7');
    Check(Pos('TEST SHOTGUN  7 / 8', Game.WeaponHudText) = 1, 'HUD text: ' + Game.WeaponHudText);

    { the wheel order: next carried weapon after the shotgun is the fists }
    Game.NextWeapon(1);
    CheckEquals(0, Game.IdealSlot, 'next weapon wraps to the fists');
    Game.NextWeapon(-1);
    CheckEquals(2, Game.IdealSlot, 'previous: the shotgun');

    { out of ammo: no shot }
    Game.SetAmmo('ammo_test_shells', 0);
    Game.Clip[2] := 0;
    Shots0 := Game.Weapon.Shots;
    Game.AttackOnce;
    Step(1);
    CheckEquals(Shots0, Game.Weapon.Shots, 'no ammo: no shot');

    { a monster fires its targets when it dies (idAI::Killed; alphalabs2's
      and delta5's spawns chain so) }
    Blob := nil;
    for M in Game.Monsters do
      if (Blob = nil) and (M.State <> msDead) and M.Model.Holder.Exists then
        Blob := M;
    Check(Blob <> nil, 'a living monster');
    if Blob <> nil then
    begin
      Blob.Model.Entity.SetValue('target', 'light_trig');
      I := Game.ActivationCount;
      Game.DamageMonster(Blob, 1000, 'damage_test_hurt', TVector3.Zero);
      Step(0.1);
      CheckEquals(I + 1, Game.ActivationCount, Blob.Model.Entity.Name + ' fired its target when killed');
      Blob.Model.Entity.SetValue('target', '');
    end;
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestWeaponPresentation;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M: TD3Monster;
  Eye, P, C, Dir: TVector3;
  R, MaxAngle, MaxBob, MaxRoll, MaxUp: Single;
  RemoveMe: TRemoveType;
  I, Flash: Integer;
  Mat: TD3Material;
  FlashSeen, LightSeen: Boolean;

  procedure Step;
  begin
    Game.Update(0.05, Eye);
    RemoveMe := rtNone;
    Map.Update(0.05, RemoveMe);
  end;

  function GunAngle: Single;
  begin
    { between the view model's forward (Doom 3 +x) and the view }
    Dir := Game.Weapon.Holder.LocalToWorldDirection(D3ToCge(Vector3(1, 0, 0))).Normalize;
    Result := RadToDeg(AngleRadBetweenVectors(Dir, Game.PlayerViewDir));
  end;

begin
  Mat := Decls.Material('models/weapons/test/muzzleflash');
  Check(Mat.StageCondition <> nil, 'the muzzle flash stage has its "if" condition');
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the weapon presentation');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    for M in Game.Monsters do
      M.Dormant := True;
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    for I := 1 to 20 do
      Step;
    Check((Game.Weapon <> nil) and (Game.Weapon.View <> nil), 'the pistol''s view model');
    if (Game.Weapon = nil) or (Game.Weapon.View = nil) then
      Exit;
    Flash := -1;
    for I := 0 to High(Game.Weapon.View.MeshMaterials) do
      if Game.Weapon.View.MeshMaterials[I] = 'models/weapons/test/muzzleflash' then
        Flash := I;
    Check(Flash >= 0, 'its muzzle flash mesh');
    if Flash < 0 then
      Exit;
    Check(not Game.Weapon.View.MeshShapes[Flash].Visible, 'the flash hides before a shot');
    Check(not Game.MuzzleFlash(P, C, R), 'no flash light before a shot');
    Check(GunAngle < 1, Format('standing still, the gun points along the view (%.2f)', [GunAngle]));

    { a shot: the flash shows, the gun kicks up, then settles }
    Game.AttackOnce;
    FlashSeen := False;
    LightSeen := False;
    MaxAngle := 0;
    for I := 1 to 6 do
    begin
      Step;
      if Game.Weapon.View.MeshShapes[Flash].Visible then
        FlashSeen := True;
      if Game.MuzzleFlash(P, C, R) then
      begin
        LightSeen := True;
        CheckNear(160, R, 'the flash light''s radius (flashRadius)');
        CheckVec3(Vector3(1, 0.8, 0.4), C, 'its color (flashColor)');
        Check(PointsDistance(P, Eye) < 60, 'near the gun');
      end;
      MaxAngle := Max(MaxAngle, GunAngle);
    end;
    CheckEquals(1, Game.Weapon.Shots, 'one shot');
    Check(FlashSeen, 'the flash mesh showed');
    Check(LightSeen, 'the flash light showed');
    Check(MaxAngle > 2, Format('the gun kicked up (%.2f degrees)', [MaxAngle]));
    for I := 1 to 10 do
      Step;
    Check(not Game.Weapon.View.MeshShapes[Flash].Visible, 'the flash hides again');
    Check(not Game.MuzzleFlash(P, C, R), 'the flash light is off again');
    Check(GunAngle < 1, Format('the kick settled (%.2f)', [GunAngle]));

    Check(Game.Weapon.Holder.RenderLayer = rlFront, 'the view model is drawn in front (the depth hack)');

    { walking (200 units a second): the gun and the view bob }
    MaxBob := 0;
    MaxAngle := 0;
    MaxRoll := 0;
    MaxUp := 0;
    for I := 1 to 20 do
    begin
      Eye := Eye + D3ToCge(Vector3(10, 0, 0));
      Step;
      MaxBob := Max(MaxBob, Game.BobFracSin);
      MaxAngle := Max(MaxAngle, GunAngle);
      MaxRoll := Max(MaxRoll, Abs(Game.ViewBobAngles.Z));
      MaxUp := Max(MaxUp, Game.ViewBobOffset.Y);
    end;
    Check(MaxRoll > 0.2, Format('the view rolls with the steps (%.2f degrees)', [MaxRoll]));
    Check((MaxUp > 0.5) and (MaxUp <= 6), Format('the view bobs up (%.2f, at most 6)', [MaxUp]));
    Game.ViewBobEnabled := False;
    Check(Game.ViewBobOffset.IsZero and Game.ViewBobAngles.IsZero, 'pm_bob 0: no view bob');
    Game.ViewBobEnabled := True;
    CheckNear(200, Game.PlayerSpeed, 'the player''s speed', 1);
    Check(MaxBob > 0.5, Format('the bob cycles (%.2f)', [MaxBob]));
    Check(MaxAngle > 0.5, Format('the gun sways while walking (%.2f degrees)', [MaxAngle]));
    for I := 1 to 10 do
      Step;
    CheckNear(0, Game.PlayerSpeed, 'standing again');
    CheckNear(0, Game.BobFracSin, 'no bob standing');
    CheckNear(0, Game.ViewBobOffset.Y, 'the view at the eye standing');

    { a landing at 400 units a second dips the view by 8 }
    for I := 1 to 4 do
    begin
      Eye := Eye - Vector3(0, 20, 0);
      Step;
    end;
    MaxUp := 0;
    for I := 1 to 6 do
    begin
      Step;
      MaxUp := Min(MaxUp, Game.ViewBobOffset.Y);
    end;
    Check((MaxUp < -4) and (MaxUp >= -8.01), Format('a landing dips the view (%.2f)', [MaxUp]));
    for I := 1 to 10 do
      Step;
    CheckNear(0, Game.ViewBobOffset.Y, 'and it comes back');

    { turning: the gun lags behind the view }
    Game.PlayerViewDir := D3ToCge(Vector3(0, 1, 0));
    Step;
    Check(GunAngle > 2, Format('the gun lags behind a turn (%.2f)', [GunAngle]));
    for I := 1 to 20 do
      Step;
    Check(GunAngle < 1, Format('then catches up (%.2f)', [GunAngle]));
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestPlayerMotion;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M: TD3Monster;
  Eye: TVector3;
  RemoveMe: TRemoveType;
  I, Health0: Integer;
  MinView: Single;

  procedure Step;
  begin
    Game.Update(0.05, Eye);
    RemoveMe := rtNone;
    Map.Update(0.05, RemoveMe);
  end;

  { walk east 10 units a step (200 units a second), rising by Rise }
  procedure Walk(const Rise: Single);
  begin
    Eye := Eye + D3ToCge(Vector3(10, 0, Rise));
    Step;
  end;

  procedure Fall(const Height, PerStep: Single);
  var
    Done: Single;
  begin
    Done := 0;
    while Done < Height - 0.01 do
    begin
      Eye := Eye - Vector3(0, Min(PerStep, Height - Done), 0);
      Done := Done + PerStep;
      Step;
    end;
    { landed: standing }
    Step;
    Step;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the player''s motion');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    for M in Game.Monsters do
      M.Dormant := True;
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    Eye := D3ToCge(Vector3(380, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 1 to 5 do
      Step;

    { a step up: the view starts 16 below and follows within 0.2 s }
    Walk(0);
    Walk(16);
    Check(Game.ViewBobOffset.Y < -9, Format('after a step up the view is below the eye (%.1f)', [Game.ViewBobOffset.Y]));
    for I := 1 to 4 do
      Walk(0);
    Check(Game.ViewBobOffset.Y > -0.01, Format('0.2 s later it caught up (%.1f)', [Game.ViewBobOffset.Y]));
    { steps in a row add up, to 32 at most }
    Walk(16);
    Walk(16);
    Check(Game.ViewBobOffset.Y < -16, Format('two steps add up (%.1f)', [Game.ViewBobOffset.Y]));
    Walk(16);
    Walk(16);
    Check(Game.ViewBobOffset.Y >= -32.01, Format('at most 32 below (%.1f)', [Game.ViewBobOffset.Y]));
    for I := 1 to 6 do
      Walk(0);
    { rising without walking (a lift) isn't a step }
    MinView := 0;
    for I := 1 to 10 do
    begin
      Eye := Eye + Vector3(0, 3, 0);
      Step;
      MinView := Min(MinView, Game.ViewBobOffset.Y);
    end;
    CheckNear(0, MinView, 'a lift doesn''t lower the view');
    Step;
    Step;

    { a fall of 100 units: a dip, no damage (delta 21) }
    Health0 := Game.Health;
    Fall(100, 25);
    CheckNear(21.32, Game.LastFallDelta, 'fall delta: 2 * 1066 * 100 / 10000', 0.01);
    CheckEquals(Health0, Game.Health, 'no damage below delta 30');
    { 200 units (delta 42.6): damage_softfall, 10 by default }
    Fall(200, 25);
    CheckEquals(Health0 - 10, Game.Health, 'a soft fall hurts by 10');
    { 250 units (delta 53): damage_hardfall, 25 }
    Game.Health := 100;
    Fall(250, 25);
    CheckEquals(75, Game.Health, 'a hard fall hurts by 25');
    { flying (noclip): no falls }
    Game.Health := 100;
    Game.PlayerFlying := True;
    Fall(250, 25);
    Game.PlayerFlying := False;
    CheckEquals(100, Game.Health, 'flying: no falling damage');
    { god mode: no damage }
    Game.God := True;
    Fall(400, 25);
    Game.God := False;
    CheckEquals(100, Game.Health, 'god mode: no falling damage');
    { a jump: the fall counts from its top }
    Game.PlayerJumping := True;
    for I := 1 to 4 do
    begin
      Eye := Eye + Vector3(0, 15, 0);
      Step;
    end;
    Game.PlayerJumping := False;
    Fall(60, 15);
    CheckNear(2 * 1066 * 60 * 0.0001, Game.LastFallDelta, 'a jump''s fall is from its top', 0.01);
    CheckEquals(100, Game.Health, 'jumping doesn''t hurt');
    { 320 units (delta 68): damage_fatalfall }
    Fall(320, 40);
    Check(Game.PlayerDead, 'a fatal fall kills');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestDamageFeedback;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M: TD3Monster;
  Eye: TVector3;
  RemoveMe: TRemoveType;
  I: Integer;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      RemoveMe := rtNone;
      Map.Update(0.05, RemoveMe);
      T := T + 0.05;
    end;
  end;

var
  MaxShift: Single;
  HealthBefore: Integer;
  Moved: TVector3;
begin
  CheckNear(120, TD3Game.FallSpeed(0), 'falling starts at 120 units a second');
  CheckNear(533, TD3Game.FallSpeed(0.5), 'Doom 3''s gravity: 1066 * 0.5 after half a second');
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for damage feedback');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    for M in Game.Monsters do
      M.Dormant := True;
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(1);
    Check(Game.SinceDamage > 100, 'not hurt yet');
    Check(Length(Game.ScreenBlobs) = 0, 'no blobs yet');

    { a hit from the front with damage_test_melee: pain, a kick, a blob }
    Game.DamagePlayer(7, 'damage_test_melee', D3ToCge(Vector3(-1, 0, 0)));
    CheckEquals(93, Game.Health, 'hurt by 7');
    CheckEquals('snd_pain_small', Game.LastPlayerSound, 'above 75 health: snd_pain_small');
    CheckEquals(1, Length(Game.ScreenBlobs), 'a blob (blob_time, mtr_blob)');
    CheckEquals('textures/test/blood_blob', Game.ScreenBlobs[0].Material, 'the blob''s material');
    Check(Abs(Game.ViewBobAngles.X) > 5, Format('the view kicks (pitch %.1f)', [Game.ViewBobAngles.X]));
    CheckNear(0, Game.SinceDamage, 'just hurt');
    { the shotgun's pellets: hits within 0.15 s make no new effects, nor
      a new cry within pain_delay }
    Game.LastPlayerSound := '';
    Game.DamagePlayer(7, 'damage_test_melee', D3ToCge(Vector3(-1, 0, 0)));
    CheckEquals(1, Length(Game.ScreenBlobs), 'no second blob at once');
    CheckEquals('', Game.LastPlayerSound, 'no cry within pain_delay');
    Step(0.6);
    CheckEquals(0, Length(Game.ScreenBlobs), 'the blob is gone after blob_time');
    CheckNear(0, Game.ViewBobAngles.Length, 'the kick is over after kick_time', 0.01);
    { cries by the health left }
    Game.Health := 60;
    Game.DamagePlayer(5);
    CheckEquals('snd_pain_medium', Game.LastPlayerSound, 'above 50: snd_pain_medium');
    Step(0.6);
    Game.Health := 40;
    Game.DamagePlayer(5);
    CheckEquals('snd_pain_large', Game.LastPlayerSound, 'above 25: snd_pain_large');
    Step(0.6);
    Game.DamagePlayer(20);
    CheckEquals('snd_pain_huge', Game.LastPlayerSound, 'below 25: snd_pain_huge');
    Step(0.6);
    { armor takes 30% (rounded up) and clanks }
    Game.Health := 100;
    Game.Armor := 30;
    Game.DamagePlayer(9);
    CheckEquals(27, Game.Armor, 'armor absorbed 3');
    { the cry comes after the armor's sound }
    Check(Game.LastPlayerSound = 'snd_pain_small', 'then the cry');
    Game.Armor := 0;
    Step(0.6);
    { a damaging fall: the landing sound, no cry }
    Game.LastPlayerSound := '';
    for I := 1 to 8 do
    begin
      Eye := Eye - Vector3(0, 25, 0);
      Step(0.05);
    end;
    Step(0.1);
    CheckEquals('snd_land_hard', Game.LastPlayerSound, 'a hard landing sounds, no pain cry');
    { double vision (dv_time 500 ms in damage_test_projectile) }
    Game.Health := 100;
    Step(1);
    CheckNear(0, Game.DoubleVisionShift, 'no double vision before');
    { the earlier hits' knockback (the view would have moved the camera) }
    Game.KnockbackMove(5);
    Game.DamagePlayer(5, 'damage_test_projectile', D3ToCge(Vector3(1, 0, 0)));
    MaxShift := 0;
    for I := 1 to 10 do
    begin
      MaxShift := Max(MaxShift, Game.DoubleVisionShift);
      Step(0.05);
    end;
    Check((MaxShift > 0.05) and (MaxShift <= 0.5), Format('double vision shifts the view (%.2f, half the screen at most)', [MaxShift]));
    CheckNear(0, Game.DoubleVisionShift, 'it ends after dv_time');
    { knockback (40 in damage_test_projectile: 200 units a second along
      the force), 80 ms without friction (idPhysics_Player::SetKnockBack:
      16 units), then slowed by Doom 3's friction to a stop: about 42 }
    CheckVec3(Vector3(200, 0, 0), Game.KnockbackVelocity, 'knockback velocity: 1000 * 40 / 200 along the force');
    Moved := TVector3.Zero;
    for I := 1 to 40 do
      Moved := Moved + Game.KnockbackMove(0.05);
    Check((CgeToD3(Moved).X > 37) and (CgeToD3(Moved).X < 47), Format('pushed about 42 units (%.1f)', [CgeToD3(Moved).X]));
    CheckNear(0, Game.KnockbackVelocity.Length, 'then stopped');
    { a def without "knockback": 20, 100 units a second }
    Step(0.5);
    Game.DamagePlayer(7, 'damage_test_melee', D3ToCge(Vector3(0, 1, 0)));
    CheckVec3(Vector3(0, 100, 0), Game.KnockbackVelocity, 'default knockback 20');
    Game.KnockbackMove(2);
    { god mode saves the health, the knockback still pushes (idPlayer::Damage) }
    Game.God := True;
    HealthBefore := Game.Health;
    Game.DamagePlayer(7, 'damage_test_melee', D3ToCge(Vector3(0, 1, 0)));
    CheckEquals(HealthBefore, Game.Health, 'god mode: no damage');
    CheckVec3(Vector3(0, 100, 0), Game.KnockbackVelocity, 'god mode: still knocked back');
    Game.God := False;
    Game.KnockbackMove(2);
    { no direction: no push }
    Game.DamagePlayer(3, 'damage_test_melee', TVector3.Zero);
    CheckNear(0, Game.KnockbackVelocity.Length, 'no direction, no knockback');
    { the armor's screen effect }
    Step(0.5);
    Game.Armor := 30;
    Game.DamagePlayer(9);
    Check(Game.ArmorPulse > 0.9, 'armor took a hit: its screen effect');
    Step(0.3);
    CheckNear(0, Game.ArmorPulse, 'it fades in 0.25 s');
    Game.Armor := 0;
    { death }
    Step(1);
    Game.DamagePlayer(1000);
    CheckEquals('snd_death', Game.LastPlayerSound, 'snd_death');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestPowerups;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M, Blob: TD3Monster;
  Eye: TVector3;
  RemoveMe: TRemoveType;
  Health0: Integer;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      RemoveMe := rtNone;
      Map.Update(0.05, RemoveMe);
      T := T + 0.05;
    end;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for powerups');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    Blob := nil;
    for M in Game.Monsters do
    begin
      M.Dormant := True;
      if M.Model.Entity.Name = 'blob_1' then
        Blob := M;
    end;
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(1);
    Check(not Game.PowerUpActive(PowerupBerserk), 'no berserk at first');
    CheckNear(1, Game.SpeedModifier, 'normal speed');

    { the berserk pickup (idItemPowerup, type 0, 20 s) }
    Eye := D3ToCge(Vector3(-220, 120, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.1);
    Check(Game.PowerUpActive(PowerupBerserk), 'berserk picked up');
    CheckNear(20, Game.PowerUpLeft(PowerupBerserk), 'for its "time"', 0.2);
    CheckEquals('snd_berserk_third', Game.LastPlayerSound, 'its sound');
    CheckEquals(0, Game.IdealSlot, 'berserk switches to the fists');
    CheckNear(1.7, Game.SpeedModifier, 'berserk runs 1.7 times as fast');
    { monsters can't hurt a berserk player; other damage still does }
    Health0 := Game.Health;
    Game.DamagePlayerByMonster(10, 'damage_test_melee', TVector3.Zero);
    CheckEquals(Health0, Game.Health, 'monsters do no damage while berserk');
    Game.DamagePlayer(10, '', TVector3.Zero);
    CheckEquals(Health0 - 10, Game.Health, 'other damage still hurts');
    { the player's damage times 1.7 (idPlayer::DamageFeedback) }
    if Blob <> nil then
    begin
      Health0 := Blob.Health;
      Game.Fire(Blob.Center - D3ToCge(Vector3(100, 0, 0)), D3ToCge(Vector3(1, 0, 0)));
      CheckEquals(Health0 - 24, Blob.Health, 'the pistol''s 14 times 1.7');
    end;
    Step(20);
    Check(not Game.PowerUpActive(PowerupBerserk), 'berserk ends after 20 s');
    CheckNear(1, Game.SpeedModifier, 'normal speed again');

    { invisibility: the view weapon turns see-through }
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(1.5);
    Check(Game.GivePowerUp(PowerupInvisibility, 3), 'invisibility given');
    Step(0.1);
    Check((Game.Weapon <> nil) and Game.Weapon.Invisible, 'the view weapon is see-through');
    CheckEquals('snd_invisibility', Game.LastPlayerSound, 'its sound');
    Step(3.1);
    Check(not Game.PowerUpActive(PowerupInvisibility), 'invisibility ends');
    Check(not Game.Weapon.Invisible, 'the weapon is solid again');

    { megahealth: 200 health (powerup_megahealth's inv_health, else 200) }
    Check(Game.Give('mega', '0'), 'mega given');
    CheckEquals(200, Game.Health, 'megahealth: 200');
    { "berserk" through the inventory, then death clears the powerups }
    Check(Game.Give('berserk', '5'), 'berserk through Give');
    Check(Game.PowerUpActive(PowerupBerserk), 'berserk again');
    Game.God := False;
    Game.DamagePlayer(1000);
    Check(not Game.PowerUpActive(PowerupBerserk), 'death clears the powerups');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ Stamina (idPlayer::AdjustSpeed), the player's body and its powerup
  skins, a knockback throwing the player up. }
{ Doom 3 BFG's armor mounted flashlight (TD3Game.MountedFlashlight, on BFG
  data): 30 s of battery, recharged ten times faster, a quarter needed to
  switch on, off when dead. }
procedure TestMountedFlashlight;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye: TVector3;
  Waited: Single;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      T := T + 0.05;
    end;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the mounted flashlight');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Check(not Game.MountedFlashlight, 'the test data has the flashlight weapon, not the mounted one');
    Game.MountedFlashlight := True;
    CheckNear(1, Game.FlashlightBattery, 'battery full at the start');
    Check(Game.ToggleMountedFlashlight, 'switched on');
    Step(0.1);
    Check(Game.MountedFlashlightLit, 'lit');
    Step(15);
    CheckNear(0.5, Game.FlashlightBattery, 'half the battery after 15 s', 0.02);
    { until it goes off (the battery charges again once it is off) }
    Waited := 0;
    while Game.MountedFlashlightOn and (Waited < 20) do
    begin
      Step(0.05);
      Waited := Waited + 0.05;
    end;
    CheckNear(15, Waited, 'the rest of the 30 s', 0.2);
    Check(not Game.MountedFlashlightOn, 'off when the battery is empty');
    CheckNear(0, Game.FlashlightBattery, 'empty', 0.02);
    Check(not Game.ToggleMountedFlashlight, 'not with an empty battery');
    Step(0.5);
    CheckNear(5 / 30, Game.FlashlightBattery, 'charged ten times faster than it drains', 0.02);
    Check(not Game.ToggleMountedFlashlight, 'not with less than a quarter');
    Step(0.5);
    Check(Game.ToggleMountedFlashlight, 'on again with a third');
    Check(not Game.ToggleMountedFlashlight, 'toggled off');
    Step(3);
    CheckNear(1, Game.FlashlightBattery, 'full again 3 s later');
    CheckNear(1, Game.FlashlightIntensity, 'full intensity without global_flashlight_intensity');
    Check(Game.ToggleMountedFlashlight, 'on');
    Game.DamagePlayer(1000);
    Step(0.1);
    Check(not Game.MountedFlashlightOn, 'off when dead');
    Check(not Game.ToggleMountedFlashlight, 'not when dead');
  finally
    Game.Free;
    World.Free;
  end;
end;

procedure TestStaminaSkinsKnockback;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M: TD3Monster;
  Eye, Move, Angles: TVector3;
  RemoveMe: TRemoveType;
  Rise, Peak, T: Single;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      RemoveMe := rtNone;
      Map.Update(0.05, RemoveMe);
      T := T + 0.05;
    end;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for stamina');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    for M in Game.Monsters do
      M.Dormant := True;
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.5);

    { stamina: full (pm_stamina 24), running drains a second a second and
      blends walking (140) with running (220) by stamina / 45 }
    CheckNear(24, Game.Stamina, 'stamina starts full');
    CheckEquals(100, Game.StaminaPercent, 'stamina 100%');
    Game.PlayerRunning := True;
    Game.PlayerMoving := True;
    Step(4);
    CheckNear(20, Game.Stamina, 'running 4 s uses 4', 0.1);
    CheckNear(20 / 45, Game.RunFraction, 'run fraction stamina / threshold', 0.01);
    CheckNear((140 * (1 - 20 / 45) + 220 * 20 / 45) / 140, Game.RunMultiplier, 'run speed blended', 0.01);
    Step(25);
    CheckNear(0, Game.Stamina, 'stamina runs out');
    CheckNear(1, Game.RunMultiplier, 'out of stamina: walking speed');
    { the run key alone (not moving) regenerates, 25% faster }
    Game.PlayerMoving := False;
    Step(4);
    CheckNear(4 * 0.75 * 1.25, Game.Stamina, 'stamina regenerates at 0.75 * 1.25', 0.1);
    Game.PlayerRunning := False;
    Game.PlayerMoving := True;
    Step(2);
    CheckNear(4 * 0.75 * 1.25 + 2 * 0.75, Game.Stamina, 'walking: at 0.75', 0.1);
    { adrenaline: stamina 100 (full speed), not used up while it lasts }
    Check(Game.GivePowerUp(PowerupAdrenaline, 5), 'adrenaline given');
    CheckNear(100, Game.Stamina, 'adrenaline: stamina 100');
    Game.PlayerRunning := True;
    Step(2);
    CheckNear(100, Game.Stamina, 'adrenaline: running uses no stamina');
    CheckNear(220 / 140, Game.RunMultiplier, 'adrenaline: full run speed', 0.01);
    Step(4);
    Check(not Game.PowerUpActive(PowerupAdrenaline), 'adrenaline ends');
    Check(Game.Stamina < 100, 'then running uses it again');
    { stopping caps it to pm_stamina }
    Game.PlayerRunning := False;
    Step(0.1);
    CheckNear(24, Game.Stamina, 'more than pm_stamina is lost when not running');
    Game.StaminaMax := 0;
    CheckEquals(-1, Game.StaminaPercent, 'pm_stamina 0: no stamina on the HUD');
    Game.PlayerRunning := True;
    Step(0.1);
    CheckNear(220 / 140, Game.RunMultiplier, 'pm_stamina 0: always full run speed', 0.01);
    Game.StaminaMax := 24;
    Game.PlayerRunning := False;
    Game.PlayerMoving := False;

    { the body: player_test's model with its skin, berserk's _berserk
      skin, skin_invisibility }
    Check(Game.PlayerModel <> nil, 'the player has a body');
    CheckEquals('skins/test/player', Game.PlayerSkinName, 'its skin');
    CheckEquals('models/test/player_armor', Game.PlayerModel.MeshMaterials[0], 'the skin''s material');
    Check(not Game.PlayerModelHolder.Exists, 'not shown in first person');
    Game.ThirdPerson := True;
    Step(0.1);
    Check(Game.PlayerModelHolder.Exists, 'shown in third person');
    CheckNear(-160, CgeToD3(Game.PlayerModelHolder.Translation).X, 'at the player', 0.01);
    CheckNear(0, CgeToD3(Game.PlayerModelHolder.Translation).Z, 'on the floor', 0.01);
    Check(Game.GivePowerUp(PowerupBerserk, 2), 'berserk given');
    Step(0.1);
    CheckEquals('skins/test/player_berserk', Game.PlayerModel.SkinName, 'berserk: the _berserk skin');
    CheckEquals('models/test/player_berserk', Game.PlayerModel.MeshMaterials[0], 'the berserk material');
    Check(Game.GivePowerUp(PowerupInvisibility, 1), 'invisibility given');
    Step(0.1);
    CheckEquals('skins/test/player_invis', Game.PlayerModel.SkinName, 'invisible: skin_invisibility');
    Step(1);
    CheckEquals('skins/test/player_berserk', Game.PlayerModel.SkinName, 'invisibility over: berserk again');
    Step(1.5);
    CheckEquals('skins/test/player', Game.PlayerModel.SkinName, 'berserk over: the normal skin');
    CheckEquals('models/test/player_armor', Game.PlayerModel.MeshMaterials[0], 'the armor again');
    { the third person camera: 80 behind, 8 up, half the pitch }
    Game.ThirdPersonClip := False;
    Angles := Vector3(30, 0, 0);
    Game.ThirdPersonView(Eye, Angles, Move);
    CheckNear(-160 - 80 * Cos(DegToRad(15)), CgeToD3(Move).X, 'third person: 80 behind', 0.01);
    CheckNear(68 + 8 + 80 * Sin(DegToRad(15)), CgeToD3(Move).Z, 'third person: 8 up, half the pitch', 0.01);
    Check(Angles.X > 0, 'looking down at the focus point');
    Game.ThirdPersonClip := True;
    Game.ThirdPerson := False;
    Step(0.1);
    Check(not Game.PlayerModelHolder.Exists, 'hidden again in first person');

    { knockback up (200 units a second): no friction, Doom 3's gravity,
      down where it started: v^2 / 2g = 18.8 units }
    Game.God := False;
    Game.Health := 100;
    Game.DamagePlayer(1, 'damage_test_projectile', Vector3(0, 1, 0));
    Check(Game.KnockbackAirborne, 'thrown off the ground');
    CheckNear(200, Game.KnockbackVelocity.Z, 'knockback 40: 200 up', 0.01);
    Rise := 0;
    Peak := 0;
    T := 0;
    while Game.KnockbackAirborne and (T < 2) do
    begin
      Move := Game.KnockbackMove(1 / 60);
      Rise := Rise + Move.Y;
      Peak := Max(Peak, Rise);
      T := T + 1 / 60;
    end;
    CheckNear(18.8, Peak, 'rises v^2 / 2g', 0.3);
    CheckNear(0.375, T, 'lands after 2 v / g', 0.03);
    CheckNear(0, Rise, 'lands where it started', 0.01);
    CheckNear(18.8, Game.KnockbackPeak, 'its peak', 0.3);
    { pushed down on the ground: the ground takes it }
    Game.DamagePlayer(1, 'damage_test_projectile', Vector3(0, -1, 0));
    Check(not Game.KnockbackAirborne, 'down: not airborne');
    CheckNear(0, Game.KnockbackVelocity.Z, 'down: no vertical speed', 0.01);
    Move := Game.KnockbackMove(10);
    { a ceiling stops the rise, then it falls }
    Game.DamagePlayer(1, 'damage_test_projectile', Vector3(0, 1, 0));
    Move := Game.KnockbackMove(0.05);
    Game.KnockbackBlocked;
    CheckNear(0, Game.KnockbackVelocity.Z, 'a ceiling stops the rise');
    Check(Game.KnockbackAirborne, 'still in the air');
    Move := Game.KnockbackMove(0.05);
    Check(Move.Y < 0, 'falls back');
    Game.KnockbackBlocked;
    Check(not Game.KnockbackAirborne, 'landed on something');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ Crouching (heights, rate, speed, the crawl bar), the body's crouch and
  death anims, the gun in its hand, the dead view. }
procedure TestCrouchAndDeath;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M: TD3Monster;
  Eye, P, Angles, ViewPos: TVector3;
  RemoveMe: TRemoveType;
  Old: Single;

  { like TViewPlay: crouch, the eye moves by the change, then the game }
  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Old := Game.EyeHeight;
      Game.UpdateCrouch(1 / 60, Eye);
      Eye := Eye + Vector3(0, Game.EyeHeight - Old, 0);
      Game.Update(1 / 60, Eye);
      RemoveMe := rtNone;
      Map.Update(1 / 60, RemoveMe);
      T := T + 1 / 60;
    end;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for crouching');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    for M in Game.Monsters do
      M.Dormant := True;
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    Eye := D3ToCge(Vector3(40, 80, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.5);
    CheckNear(68, Game.EyeHeight, 'standing eye height');
    CheckNear(74, Game.PlayerBodyHeight, 'standing: 74 high');

    { crouching: the eye eases to 32 by 0.87 a frame, the feet stay }
    Game.PlayerCrouchHeld := True;
    Step(1 / 60);
    Check(Game.Crouched, 'crouched');
    CheckNear(32 + 36 * 0.87, Game.EyeHeight, 'one frame: pm_crouchrate', 0.01);
    Step(1);
    CheckNear(32, Game.EyeHeight, 'crouched eye height');
    CheckNear(0, CgeToD3(Game.PlayerFeet).Z, 'the feet stay on the floor', 0.01);
    CheckNear(38, Game.PlayerBodyHeight, 'crouched: 38 high');
    CheckNear(80 / 140, Game.CrouchSpeedScale, 'crouch speed 80');
    { holding crouch isn't running: no stamina used }
    Game.PlayerRunning := True;
    Game.PlayerMoving := True;
    Step(1);
    CheckNear(24, Game.Stamina, 'crouched running uses no stamina');
    Game.PlayerRunning := False;
    Game.PlayerMoving := False;

    { under the crawl bar (x 112..128, bottom at 52) it can't stand up }
    Eye := D3ToCge(Vector3(120, 80, 32));
    Game.PlayerCrouchHeld := False;
    Step(0.5);
    Check(not Game.CanStandUp(Eye), 'no room under the bar');
    { with Doom 3's box through the map's triangles }
    Game.PlayerByPhysics := True;
    Check(not Game.CanStandUp(Eye), 'the box: no room under the bar');
    Check(Game.CanStandUp(D3ToCge(Vector3(170, 80, 32))), 'the box: room beside it');
    Game.PlayerByPhysics := False;
    Check(Game.Crouched, 'stays crouched under the bar');
    CheckNear(32, Game.EyeHeight, 'eye stays low under the bar');
    Eye := D3ToCge(Vector3(170, 80, 32));
    Step(0.1);
    Check(not Game.Crouched, 'out from under it: stands up');
    Step(1);
    CheckNear(68, Game.EyeHeight, 'standing again');

    { the body: crouch anim, the gun in its hand }
    Game.ThirdPerson := True;
    Step(0.5);
    Check((Game.Weapon <> nil) and (Game.Weapon.World <> nil), 'the gun has a world model');
    Check(Game.Weapon.WorldHolder.Exists, 'the gun shows in the body''s hand');
    CheckEquals('arm_r', Game.Weapon.AttachJoint, 'on joint_attach');
    Check(Game.PlayerModel.JointPosition('arm_r', P), 'the body has arm_r');
    CheckNear(P.X, Game.Weapon.WorldHolder.Translation.X, 'at the joint (x)', 0.01);
    CheckNear(P.Y, Game.Weapon.WorldHolder.Translation.Y, 'at the joint (height)', 0.01);
    { the world model's muzzle flash: its flash surface, and the flash
      light at its flash joint in third person }
    Game.Weapon.FlashStart := Game.Time;
    Step(1 / 60);
    Check(Game.Weapon.World.MeshShapes[1].Visible, 'the world model''s flash surface shows');
    Check(Game.MuzzleFlash(P, ViewPos, Old), 'third person: the flash light');
    Check(Game.Weapon.World.JointPosition('flash', Angles), 'the world model has a flash joint');
    Angles := Game.Weapon.World.Scene.LocalToWorld(Angles);
    Check((P - Angles).Length < 20, 'the flash light at the world model''s flash joint');
    Step(0.3);
    Check(not Game.Weapon.World.MeshShapes[1].Visible, 'the flash surface is gone');
    { crouch_down once, then the crouch loop }
    Game.PlayerCrouchHeld := True;
    Step(3 / 60);
    CheckEquals('crouch_down', Game.PlayerModel.PlayingAnim, 'crouching: crouch_down');
    Step(0.5);
    CheckEquals('crouch', Game.PlayerModel.PlayingAnim, 'crouched: the crouch anim');
    Check(Game.PlayerModel.JointPosition('body', P), 'the body joint');
    CheckNear(18, CgeToD3(P).Z, 'crouched: the body 22 lower', 1);
    Game.PlayerCrouchHeld := False;
    Step(3 / 60);
    CheckEquals('crouch_up', Game.PlayerModel.PlayingAnim, 'standing up: crouch_up');
    Step(1);
    CheckEquals('idle', Game.PlayerModel.PlayingAnim, 'then idle');
    Game.ThirdPerson := False;

    { death: the eye goes down to 10 (pm_deadviewheight), the body plays
      its death anim once and lies on the floor; pm_thirdPersonDeath backs
      the view away from it }
    Game.ThirdPersonDeath := True;
    { the death anim (the ragdoll is TestBrassAndRagdoll's) }
    Game.RagdollEnabled := False;
    Game.God := False;
    Game.DamagePlayer(1000);
    Check(Game.PlayerDead, 'dead');
    Check(Game.ThirdPersonActive, 'dead with pm_thirdPersonDeath: third person');
    Step(2);
    CheckNear(10, Game.EyeHeight, 'dead eye height', 0.1);
    CheckNear(20, Game.PlayerBodyHeight, 'dead: 20 high');
    Check(Game.PlayerModelHolder.Exists, 'the body shows dead');
    CheckEquals('death', Game.PlayerModel.PlayingAnim, 'the death anim');
    Check(Game.PlayerModel.JointPosition('body', P), 'the body joint dead');
    Check(CgeToD3(P).Z < 15, 'lying on the floor');
    Check(not Game.Weapon.WorldHolder.Exists, 'dead: the gun is gone');
    Angles := Vector3(0, 0, 0);
    Game.ThirdPersonView(Eye, Angles, ViewPos);
    CheckNear(20 + 120 * 2 / 3, (CgeToD3(Eye) - CgeToD3(ViewPos)).X, 'backing away (20 + 120 * t / 3)', 0.5);
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ Brass (def_ejectBrass from the eject joints) and the dead body's
  ragdoll. }
procedure TestBrassAndRagdoll;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M: TD3Monster;
  Eye, P, Head, Feet: TVector3;
  RemoveMe: TRemoveType;
  I: Integer;
  AllAbove: Boolean;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(1 / 60, Eye);
      RemoveMe := rtNone;
      Map.Update(1 / 60, RemoveMe);
      T := T + 1 / 60;
    end;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for brass');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    for M in Game.Monsters do
      M.Dormant := True;
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    Eye := D3ToCge(Vector3(-20, -20, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(1.5);
    Check(Game.Weapon <> nil, 'a weapon for brass');
    CheckEquals('debris_test_brass', Game.Weapon.BrassDef, 'def_ejectBrass');

    { from the view model's eject joint, 40 * (forward + left + up) }
    Check(Game.EjectBrass(Game.Weapon), 'brass ejected');
    CheckEquals(1, Game.Brass.Count, 'one casing');
    Check(Game.Weapon.View.JointPosition('eject', P), 'the view model has an eject joint');
    P := Game.Weapon.View.Scene.LocalToWorld(P);
    CheckNear(0, (Game.Brass[0].Position - P).Length, 'at the view model''s eject joint', 0.01);
    CheckNear(40, CgeToD3(Game.Brass[0].Velocity).X, 'forward 40', 0.5);
    CheckNear(40, CgeToD3(Game.Brass[0].Velocity).Y, 'left 40', 0.5);
    CheckNear(40, CgeToD3(Game.Brass[0].Velocity).Z, 'up 40', 0.5);
    Step(2);
    Check(Game.Brass[0].Resting, 'the casing lies on the floor');
    CheckNear(0, CgeToD3(Game.Brass[0].Position).Z, 'on the floor', 1);
    Step(2.5);
    CheckEquals(0, Game.Brass.Count, 'gone after its fuse (4 s)');
    { long frames (software rendering in CI: 0.34 s) still let it rest }
    Check(Game.EjectBrass(Game.Weapon), 'brass ejected again');
    for I := 1 to 6 do
      Game.Update(0.34, Eye);
    Check(Game.Brass[0].Resting, 'the casing rests with long frames too');
    Step(2.5);
    CheckEquals(0, Game.Brass.Count, 'gone after its fuse again');
    { a shot ejects one (ejectBrassDelay 0) }
    Game.AttackOnce;
    Step(1);
    CheckEquals(1, Game.Brass.Count, 'a shot ejects a casing');
    { third person: from the world model's eject joint }
    Game.ThirdPerson := True;
    Step(0.2);
    Check(Game.EjectBrass(Game.Weapon), 'brass in third person');
    Check(Game.Weapon.World.JointPosition('eject', P), 'the world model has an eject joint');
    P := Game.Weapon.World.Scene.LocalToWorld(P);
    CheckNear(0, (Game.Brass[Game.Brass.Count - 1].Position - P).Length,
      'at the world model''s eject joint', 0.01);
    Game.ShowBrass := False;
    Check(not Game.EjectBrass(Game.Weapon), 'g_showBrass 0: none');
    Game.ShowBrass := True;

    { the ragdoll: player_test has "ragdoll"; it falls over, lies on the
      floor and settles }
    Feet := CgeToD3(Game.PlayerFeet);
    Game.God := False;
    Game.DamagePlayer(1000, 'damage_test_projectile', D3ToCge(Vector3(1, 0, 0)));
    Step(0.1);
    Check(Game.PlayerRagdoll <> nil, 'dead: a ragdoll');
    Check((Game.PlayerRagdoll <> nil) and (Game.PlayerRagdoll.Figure <> nil) and
      (Game.PlayerRagdoll.Figure.Name = 'test_player'), 'the player''s articulated figure');
    Step(4);
    Check((Game.PlayerRagdoll <> nil) and Game.PlayerRagdoll.Settled, 'the ragdoll settles');
    Check(Game.PlayerModel.JointPosition('head', Head), 'the head joint');
    Head := CgeToD3(Game.PlayerModel.Scene.LocalToWorld(Head));
    Check(Head.Z < 30, 'the head is down (fell over)');
    Check(Vector2(Head.X - Feet.X, Head.Y - Feet.Y).Length > 20, 'the head away from the feet');
    AllAbove := True;
    for I := 0 to High(Game.PlayerModel.Pose) do
      if CgeToD3(Game.PlayerModel.Scene.LocalToWorld(D3ToCge(Game.PlayerModel.Pose[I].Position))).Z < -1 then
        AllAbove := False;
    Check(AllAbove, 'no joint under the floor (player)');
    Check(not Game.Weapon.WorldHolder.Exists, 'the gun is gone');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ Articulated figures: the generated ones and a retail-like snippet. }
procedure TestArticulatedFigures;
const
  Retail =
    'settings { model "monster_zombie" friction 0.01, 0.01, 0.8, 0.5 totalMass -1 }' + LineEnding +
    'body "waist" { joint "Waist" mod orientation model dodecahedron( ( -8, -8, -8 ), ( 8, 8, 8 ) )' + LineEnding +
    '  origin bonecenter( "Hips", "Waist" ) density 0.2 containedJoints "*Hips -*Chest" }' + LineEnding +
    'body "luparm" { joint "Luparm" model bone( joint( "Luparm" ), joint( "Lloarm" ), 6 ) origin joint( "Luparm" ) }' + LineEnding +
    'universalJoint "waist_chest" { body1 "chest" body2 "waist" position joint( "Chest" ) shafts ( 0, 0, 1 ), ( 0, 0, -1 )' + LineEnding +
    '  pyramid ( 0, 0, -1 ), 30, 60, 0 friction 0.2 }' + LineEnding +
    'fixed "f" { body1 "a" body2 "b" }' + LineEnding +
    'spring "s" { body1 "a" body2 "b" anchor1 ( 1, 2, 3 ) anchor2 ( 4, 5, 6 ) friction 0.9 stretch 100 compress 0 damping 0.5 restLength 0 minLength 0 maxLength 10 }' + LineEnding +
    'hinge "knee" { body1 "thigh" body2 "calf" position joint( "Knee" ) axis ( 0, 1, 0 ) limit 30, 120, 0 }' + LineEnding +
    'unknownblock { a b c }';
var
  AF: TD3ArticulatedFigure;
  B: TD3AFBody;
  Ok: Boolean;
  P: TVector3;
  Model: TD3Md5Model;
  Joints: specialize TArray<Integer>;
begin
  CheckEquals(2, Decls.DeclCount(dtAF), 'articulated figure decls');
  AF := ArticulatedFigure('test_blob');
  Check(AF <> nil, 'test_blob af');
  if AF = nil then
    Exit;
  CheckEquals('test_blob', AF.ModelName, 'its settings'' model');
  CheckEquals(6, AF.Bodies.Count, 'six bodies');
  CheckEquals(5, AF.Constraints.Count, 'five constraints');
  B := AF.Bodies[AF.BodyIndex('torso')];
  CheckEquals('body', B.JointName, 'the torso''s joint');
  CheckEquals('box', B.ModelKind, 'a box');
  CheckNear(14, B.Radius, 'radius: half its smallest size');
  { idPhysics_AF: density, friction, selfCollision; the mass from the box }
  CheckNear(0.2, B.Density, 'the torso''s density');
  Check(B.HasFriction, 'its own friction');
  CheckNear(0.8, B.ContactFriction, 'its contact friction');
  CheckNear(0.01, B.LinearFriction, 'its linear friction');
  Check(B.SelfCollision, 'selfCollision by default');
  CheckNear(0.2 * Abs((B.ModelMaxs.X - B.ModelMins.X) * (B.ModelMaxs.Y - B.ModelMins.Y) *
    (B.ModelMaxs.Z - B.ModelMins.Z)), B.Mass, 'mass: density times the box''s volume', 0.01);
  CheckNear(0.8, AF.ContactFriction, 'the settings'' contact friction');
  Check(AF.SelfCollision, 'the settings'' selfCollision');
  CheckNear(-1, AF.TotalMass, 'no totalMass');
  P := B.Origin.Evaluate(nil, Ok);
  CheckNear(45, P.Z, 'its origin');
  Model := Md5Cache.Model('models/md5/test/blob.md5mesh');
  Joints := B.JointList(Model.Joints);
  CheckEquals(1, Length(Joints), 'the torso moves the body joint (not origin, the root)');
  CheckEquals(Ord(acBallAndSocket), Ord(AF.Constraints[0].Kind), 'the neck: ball and socket');
  { (the cone's 40 is its full width: 20 each way) }
  CheckNear(20, AF.Constraints[0].LimitAngle, 'its cone');
  CheckEquals(Ord(acUniversal), Ord(AF.Constraints[1].Kind), 'a shoulder: universal');
  CheckEquals(Ord(avJoint), Ord(AF.Constraints[1].Anchor.Kind), 'positioned at joint( arm_l )');
  P := AF.Constraints[1].Anchor.Evaluate(Model.Joints, Ok);
  Check(Ok and (P.Y = 22) and (P.Z = 60), 'at the arm_l joint');
  CheckEquals(Ord(acHinge), Ord(AF.Constraints[3].Kind), 'a hip: hinge');
  CheckNear(90, AF.Constraints[3].LimitAngle, 'its limit''s width');
  Check(ArticulatedFigure('test_player') <> nil, 'test_player af');
  Check(ArticulatedFigure('no_such_af') = nil, 'no such af');

  AF := ParseArticulatedFigure('retail', Retail);
  try
    CheckEquals('monster_zombie', AF.ModelName, 'retail: settings');
    CheckEquals(2, AF.Bodies.Count, 'retail: bodies');
    CheckEquals(4, AF.Constraints.Count, 'retail: constraints (unknown block skipped)');
    CheckEquals(Ord(avBoneCenter), Ord(AF.Bodies[0].Origin.Kind), 'bonecenter origin');
    CheckEquals('Hips', AF.Bodies[0].Origin.Joint1, 'bonecenter''s first joint');
    CheckEquals('*Hips -*Chest', AF.Bodies[0].ContainedJoints, 'contained joints');
    CheckEquals('bone', AF.Bodies[1].ModelKind, 'a bone model');
    CheckNear(3, AF.Bodies[1].Radius, 'a bone''s radius: half its width');
    CheckNear(30, AF.Constraints[0].LimitAngle, 'a pyramid: its larger angle (half of its width)');
    CheckEquals(Ord(acFixed), Ord(AF.Constraints[1].Kind), 'fixed');
    CheckEquals(Ord(acSpring), Ord(AF.Constraints[2].Kind), 'spring');
    Check(AF.Constraints[2].HasAnchor and (AF.Constraints[2].Anchor.Point.Z = 3), 'a spring''s anchor1');
    CheckNear(120, AF.Constraints[3].LimitAngle, 'a hinge''s limit width');
  finally
    AF.Free;
  end;
end;

{ A monster killed falls as its ragdoll and stays. }
procedure TestMonsterRagdoll;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  A: TD3Actor;
  M, Blob: TD3Monster;
  Eye, P: TVector3;
  RemoveMe: TRemoveType;
  I, Shots: Integer;
  AllAbove: Boolean;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(1 / 60, Eye);
      RemoveMe := rtNone;
      Map.Update(1 / 60, RemoveMe);
      T := T + 1 / 60;
    end;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for monster ragdolls');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    Blob := nil;
    for M in Game.Monsters do
    begin
      M.Dormant := True;
      if M.Model.Entity.Name = 'blob_1' then
        Blob := M;
    end;
    Check(Blob <> nil, 'blob_1');
    if Blob = nil then
      Exit;
    Eye := Blob.Center - D3ToCge(Vector3(150, 0, 0));
    Step(0.5);
    Shots := 0;
    while (Blob.State <> msDead) and (Shots < 20) do
    begin
      Game.Fire(Blob.Center - D3ToCge(Vector3(100, 0, 0)), D3ToCge(Vector3(1, 0, 0)));
      Inc(Shots);
      Step(0.4);
    end;
    Check(Blob.State = msDead, 'blob_1 shot dead');
    Check(Blob.Ragdoll <> nil, 'a ragdoll (its "ragdoll" test_blob)');
    if Blob.Ragdoll = nil then
      Exit;
    Check(Blob.Ragdoll.Figure <> nil, 'with its articulated figure');
    CheckEquals(11, Blob.Ragdoll.ParticleCount, '6 bodies and 5 anchors');
    Check(Blob.Model.Instance.PoseLocked, 'the ragdoll owns the pose');
    Step(5);
    Check(Blob.Ragdoll.Settled, 'it settles');
    Check(Blob.Model.Holder.Exists, 'the corpse stays (no sinking away)');
    Check(Blob.Model.Instance.JointPosition('head', P), 'its head');
    P := CgeToD3(Blob.Model.Instance.Scene.LocalToWorld(P));
    Check(P.Z < 50, 'the head came down');
    AllAbove := True;
    for I := 0 to High(Blob.Model.Instance.Pose) do
      if CgeToD3(Blob.Model.Instance.Scene.LocalToWorld(
         D3ToCge(Blob.Model.Instance.Pose[I].Position))).Z < -1 then
        AllAbove := False;
    Check(AllAbove, 'no joint under the floor');
    Check(not Blob.Model.Holder.Pickable, 'the corpse isn''t shot');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestSplashDamage;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  M: TD3Monster;
  P: TD3Projectile;
  I, Before: Integer;
  Eye: TVector3;
  L: TCastlePointLight;
  RemoveMe: TRemoveType;
  Texm: TMatrix3;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for splash damage');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    for M in Game.Monsters do
      M.Dormant := True;
    Game.NoTarget := True;
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    { down onto the floor 40 units east of the player: 24 from its box }
    P := Game.SpawnProjectile('projectile_test', 'test', D3ToCge(Vector3(-120, -160, 40)),
      D3ToCge(Vector3(0, 0, -500)));
    Check(P <> nil, 'spawn projectile_test');
    if P = nil then
      Exit;
    CheckEquals(6, P.SplashDamage, 'def_splash_damage damage');
    CheckNear(80, P.SplashRadius, 'def_splash_damage radius');
    Check(not P.DetonateOnFuse, 'detonate_on_fuse is off by default');
    { its light while it flies (light_radius), and the explosion's }
    Check(P.Light <> nil, 'the projectile has its light');
    CheckNear(200, P.ExplodeLightRadius, 'explode_light_radius');
    CheckNear(0.5, P.ExplodeLightFade, 'explode_light_fadetime');
    Game.Update(0.05, Eye);
    if (Game.Projectiles.Count > 0) and (Game.Projectiles[0].Light <> nil) then
      CheckVectorNear(Game.Projectiles[0].Position, Game.Projectiles[0].Light.Translation,
        'the light flies with it', 0.01);
    Check(Game.Projectiles[0].Light.InternalLightNode.Field('d3_light_matrix_') <> nil,
      'the flying light is a light volume');
    { its volume stays light_radius (100) as it moves: the box's corner }
    CheckNear(100 * Sqrt(3) + 1, Game.Projectiles[0].Light.Radius, 'the flying light keeps its size', 0.01);
    for I := 1 to 4 do
      Game.Update(0.05, Eye);
    CheckEquals(0, Game.Projectiles.Count, 'it exploded on the floor');
    CheckEquals(1, Game.FadingLights.Count, 'the explosion''s light');
    if Game.FadingLights.Count = 1 then
    begin
      Check(Game.FadingLights[0].Light.Intensity < 1.5 * Map.EffectiveLightScale * 2,
        'the explosion light fades');
      for I := 1 to 12 do
        Game.Update(0.05, Eye);
      CheckEquals(0, Game.FadingLights.Count, 'faded out after explode_light_fadetime');
    end;
    { a dynamic light's shader animates: lights/test_flash strobes
      (testStrobeTable[ time * 2 ] times the color: 1 at 0, 0.2 an eighth
      of a second later) and turns, from when the light was made }
    Before := Map.DynamicLightCount;
    L := TCastlePointLight.Create(nil);
    try
      Map.Add(L);
      if Map.DynamicLightVolume(L, Vector3(0, 0, 40), 100, Map.PointLightProfile('lights/test_flash')) then
      begin
        Map.SetDynamicLightImages(L, 'lights/test_flash');
        Map.SetDynamicLightColor(L, Vector3(0.5, 1, 0.25), 3);
        CheckEquals(Before + 1, Map.DynamicLightCount, 'the map animates the light');
        CheckVectorNear(Vector3(0.5, 1, 0.25), L.Color, 'the shader''s color at its start', 0.01);
        CheckNear(3, L.Intensity, 'its intensity', 0.01);
        Texm := TMatrix3.Identity;
        if L.InternalLightNode.Field('d3_light_texm_') is TSFMatrix3f then
          Texm := TSFMatrix3f(L.InternalLightNode.Field('d3_light_texm_')).Value;
        RemoveMe := rtNone;
        Map.Update(0.125, RemoveMe);
        CheckVectorNear(Vector3(0.1, 0.2, 0.05), L.Color, 'the strobe table an eighth of a second later', 0.01);
        if LightAtlasOn and (L.InternalLightNode.Field('d3_light_texm_') is TSFMatrix3f) then
          Check(not TMatrix3.PerfectlyEquals(Texm, TSFMatrix3f(L.InternalLightNode.Field('d3_light_texm_')).Value),
            'the image turns');
        { the start again (a new muzzle flash) }
        Map.RestartDynamicLight(L);
        CheckVectorNear(Vector3(0.5, 1, 0.25), L.Color, 'restarted: the table''s start', 0.01);
      end;
    finally
      FreeAndNil(L);
    end;
    CheckEquals(Before, Map.DynamicLightCount, 'a freed light leaves the map''s list');
    { 6 * (1 - 24 / 80) }
    CheckEquals(96, Game.Health, 'the splash hurt the player by distance');
    { a direct hit: only def_damage (RadiusDamage ignores the one hit) }
    Game.SpawnProjectile('projectile_test', 'test', D3ToCge(Vector3(-60, -160, 40)),
      D3ToCge(Vector3(-500, 0, 0)));
    for I := 1 to 8 do
      Game.Update(0.05, Eye);
    CheckEquals(91, Game.Health, 'a direct hit takes def_damage only');
    { out of the radius: no splash }
    Game.SpawnProjectile('projectile_test', 'test', D3ToCge(Vector3(-40, -160, 40)),
      D3ToCge(Vector3(0, 0, -500)));
    for I := 1 to 5 do
      Game.Update(0.05, Eye);
    CheckEquals(91, Game.Health, 'no splash 104 units away');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ idMoveableItem: shots push it, its pickup box follows (item_clip_1 made
  one here) }
procedure TestMoveableItems;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  I: Integer;
  It: TD3Item;
  Far: TVector3;
  Box0: TBox3D;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for moveable items');
    for I := 0 to Map.MapFile.Entities.Count - 1 do
      if Map.MapFile.Entities[I].Name = 'item_clip_1' then
        Map.MapFile.Entities[I].SetValue('spawnclass', 'idMoveableItem');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    It := Game.ItemOf(Game.FindEntity('item_clip_1'));
    Check((It <> nil) and (It.Moveable <> nil), 'item_clip_1 has physics');
    if (It = nil) or (It.Moveable = nil) then
      Exit;
    Box0 := It.Box;
    Far := D3ToCge(Vector3(-200, 100, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Check(Game.PushMoveableAt(It.Brush.Scene.BoundingBox.Center, D3ToCge(Vector3(0, 20000, 0))), 'a shot pushes it');
    for I := 1 to 20 do
      Game.Update(0.05, Far);
    Check(CgeToD3(It.Brush.Scene.Translation).Y > -210 + 5, 'it slid along the shot');
    Check(It.Box.Center.Y - Box0.Center.Y > 5, 'its pickup box went with it');
    { a wound in front of room A's west wall (x = -256) splats blood on it
      (blob_1's mtr_splat_flesh) }
    I := Game.Decals.Decals.Count;
    Game.EmitWound(Game.FindEntity('blob_1'), nil, D3ToCge(Vector3(-220, 0, 40)), D3ToCge(Vector3(1, 0, 0)));
    CheckEquals(I + 1, Game.Decals.Decals.Count, 'a blood splat on the wall behind the wound');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ a light bound to a mover rides with it (light_trig bound to lift_1 here) }
procedure TestLightBinding;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  I, L: Integer;
  Lift: TCastleTransform;
  Far, Loc0, Lift0: TVector3;
  Moved: Boolean;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for light bindings');
    for I := 0 to Map.MapFile.Entities.Count - 1 do
      if Map.MapFile.Entities[I].Name = 'light_trig' then
        Map.MapFile.Entities[I].SetValue('bind', 'lift_1');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    L := Map.FindLight('light_trig');
    Check(L >= 0, 'light_trig');
    if (L < 0) or (Map.FindBrush('lift_1') = nil) then
      Exit;
    Lift := Map.FindBrush('lift_1').Scene;
    Loc0 := Map.Light(L).Location;
    Lift0 := Lift.Translation;
    Far := D3ToCge(Vector3(-200, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    { the map script moves the lift up 64 and down }
    Moved := False;
    for I := 1 to 60 do
    begin
      Game.Update(0.05, Far);
      if (Lift.Translation - Lift0).Length > 10 then
      begin
        Moved := True;
        Break;
      end;
    end;
    Check(Moved, 'the lift moves');
    CheckNear(0, ((Map.Light(L).Location - Loc0) - (Lift.Translation - Lift0)).Length,
      'the light moved as much as the lift', 0.5);
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ target_enableweapons (idTarget_EnableLevelWeapons) and target_removeweapons }
procedure TestWeaponTargets;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  T: TD3MapEntity;
  Far: TVector3;
  I, Pistol: Integer;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  T := TD3MapEntity.Create;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for weapon targets');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Far := D3ToCge(Vector3(-200, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 1 to 10 do
      Game.Update(0.1, Far);
    Check(not Game.WeaponsDisabled, 'no no_Weapons in the test map');
    Pistol := Game.WeaponSlot('weapon_test_pistol');
    Check(Game.HasWeapon(Pistol), 'the pistol at the start');
    T.SetValue('classname', 'target_enableweapons');
    T.SetValue('disable', '1');
    Game.Activate(T);
    Check(Game.WeaponsDisabled, 'disable 1: weapons disabled');
    T.SetValue('disable', '0');
    T.SetValue('weapon', 'weapon_test_fists');
    Game.Activate(T);
    Check(not Game.WeaponsDisabled, 'disable 0: enabled again');
    T.Pairs.Clear;
    T.SetValue('classname', 'target_removeweapons');
    T.SetValue('weapon', 'weapon_test_pistol');
    Game.Activate(T);
    Check(not Game.HasWeapon(Pistol), 'target_removeweapons removes the pistol');
  finally
    T.Free;
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ burn deaths: the material's burn-away stage (alphaTest over time - parm7),
  the skin alpha tested by its dissolve image }
procedure TestBurnAway;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  M: TD3Material;
  Ctx: TD3ExprContext;
  A: TD3Actor;
  I: Integer;
  App: TAppearanceNode;
  Far: TVector3;
  Img, Src: TCastleImage;
begin
  M := Decls.Material('models/test/blob');
  CheckEquals('models/test/blob_bmp.tga', M.BurnImage, 'the burn stage''s dissolve map');
  Check(M.BurnAlphaTest <> nil, 'its alphaTest expression');
  if M.BurnAlphaTest = nil then
    Exit;
  Ctx := Default(TD3ExprContext);
  Ctx.Time := 2;
  Ctx.Parms[7] := 1;
  CheckNear(0.35, M.BurnAlphaTest.Eval(Ctx), '0.05 + 0.3 * (time - parm7)', 0.001);
  { the burning skin: the diffuse colors with the dissolve image's
    brightness as alpha (blob_bmp has no alpha channel) }
  Img := EvaluateImageProgram('castlealphafrom(models/test/blob_d.tga,models/test/blob_bmp.tga)', ikColor);
  try
    Check(Img is TRGBAlphaImage, 'castlealphafrom makes an RGBA image');
    if Img <> nil then
      Check(Img.HasAlpha, 'with an alpha channel');
  finally
    Img.Free;
  end;
  { a camera cube map's face turned for CGE's background: transform 6
    (transposed, flipped top to bottom) is a quarter turn counter-clockwise:
    the source's bottom left pixel goes to the bottom right }
  Src := EvaluateImageProgram('models/test/blob_d.tga', ikColor);
  Img := EvaluateImageProgram('castlecubeface(6, models/test/blob_d.tga)', ikColor);
  try
    Check((Src <> nil) and (Img <> nil), 'castlecubeface reads its image');
    if (Src <> nil) and (Img <> nil) then
    begin
      CheckEquals(Src.Height, Img.Width, 'transposed: the width is the height');
      CheckVectorNear(Src.Colors[0, 0, 0].XYZ, Img.Colors[Img.Width - 1, 0, 0].XYZ,
        'the bottom left pixel is at the bottom right', 0.001);
      CheckVectorNear(Src.Colors[Src.Width - 1, 0, 0].XYZ, Img.Colors[Img.Width - 1, Img.Height - 1, 0].XYZ,
        'the bottom right pixel is at the top right', 0.001);
    end;
  finally
    Src.Free;
    Img.Free;
  end;
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for burns');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    A := nil;
    for I := 0 to Game.Actors.Count - 1 do
      if Game.Actors[I].Model.Entity.Name = 'blob_scripted_1' then
        A := Game.Actors[I];
    Check(A <> nil, 'blob_scripted_1 is an actor');
    if A = nil then
      Exit;
    Far := D3ToCge(Vector3(-200, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.ActorBurn(A);
    Check(Length(A.BurnMeshes) > 0, 'its skin burns away');
    if Length(A.BurnMeshes) = 0 then
      Exit;
    App := A.Model.Instance.MeshShapes[A.BurnMeshes[0]].Appearance;
    Check(App.AlphaMode = amMask, 'alpha tested');
    Check(Pos('castlealphafrom', TImageTextureNode(TMaterialNode(App.Material).DiffuseTexture).FdUrl.Items[0]) > 0,
      'its diffuse texture with the dissolve image''s alpha');
    for I := 1 to 20 do
      Game.Update(0.05, Far);
    { the cutoff is a shared effect's uniform: the appearance's own (baked
      into the shader code) stays, so a burn links no new programs a frame }
    CheckNear(0.01, App.AlphaCutoff, 'the appearance''s cutoff stays', 0.0001);
    Check((Length(A.BurnCutoffs) > 0) and (A.BurnCutoffs[0] <> nil), 'a burn cutoff uniform');
    if (Length(A.BurnCutoffs) > 0) and (A.BurnCutoffs[0] <> nil) then
    begin
      CheckNear(0.05 + 0.3 * 1, A.BurnCutoffs[0].Value, 'the cutoff after 1 s', 0.03);
      Check((A.BurnCutoffs[0].ParentNode is TEffectNode) and TEffectNode(A.BurnCutoffs[0].ParentNode).SharedUniforms,
        'in an effect sharing its program');
    end;
    Check((Length(A.BurnEdges) > 0) and (A.BurnEdges[0] <> nil), 'a burning edge');
    if (Length(A.BurnEdgeCutoffs) > 0) and (A.BurnEdgeCutoffs[0] <> nil) then
      CheckNear(0.3 * 1, A.BurnEdgeCutoffs[0].Value, 'the edge''s cutoff after 1 s, a little lower', 0.03)
    else
      Check(False, 'the edge''s cutoff uniform');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ sound item 6: a shader's random file, shakes, the path through portals }
procedure TestSoundShakesAndPaths;
var
  FirstPortal: Integer;
  Heard: TVector3;
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye, RoomB: TVector3;
  Url, LastUrl: String;
  I, Repeats: Integer;
  SawStep, SawDoor: Boolean;
  Door1: TD3Mover;
  Shut, Open: Single;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for sounds');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    { test_pair: both files, never the same twice in a row }
    LastUrl := '';
    Repeats := 0;
    SawStep := False;
    SawDoor := False;
    for I := 1 to 20 do
    begin
      Url := Game.SoundFromShader('test_pair').Url;
      if Url = LastUrl then
        Inc(Repeats);
      SawStep := SawStep or (Pos('step', Url) > 0);
      SawDoor := SawDoor or (Pos('door', Url) > 0);
      LastUrl := Url;
    end;
    Check(SawStep and SawDoor, 'test_pair plays both files');
    CheckEquals(0, Repeats, 'never the same file twice in a row');

    { test_shake near the player shakes the view while it plays }
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Eye);
    Game.PlaySoundAt('test_shake', Eye);
    Game.Update(0.05, Eye);
    Check(not Game.ViewBobAngles.IsZero(0.0001), 'a shaking sound shakes the view');
    for I := 1 to 60 do
      Game.Update(0.05, Eye);
    Check(Game.ViewBobAngles.IsZero(0.01), 'the shake ends with the sound');

    { the path from room B to room A: through the doorway's portal, 150
      longer with door_1 shut }
    RoomB := D3ToCge(Vector3(420, -100, 40));
    Eye := D3ToCge(Vector3(-100, 0, 40));
    CheckNear(10, Game.SoundPathDistance(Eye, Eye + Vector3(10, 0, 0)), 'one area: the straight line', 0.01);
    Door1 := nil;
    for I := 0 to Game.Movers.Count - 1 do
      if Game.Movers[I].Brush.Entity.Name = 'door_1' then
        Door1 := Game.Movers[I];
    Check(Door1 <> nil, 'door_1');
    if Door1 = nil then
      Exit;
    Check(Length(Door1.Portals) > 0, 'door_1 closes a portal');
    Game.Update(0.05, Eye);
    Shut := Game.SoundPathDistance(RoomB, Eye);
    Check(Shut >= (RoomB - Eye).Length + 150 - 1, Format('a shut door adds 150 (%.0f, straight %.0f)', [Shut, (RoomB - Eye).Length]));
    Game.Activate(Door1.Brush.Entity);
    for I := 1 to 30 do
      Game.Update(0.05, Eye);
    Open := Game.SoundPathDistance(RoomB, Eye);
    CheckNear(Shut - 150, Open, 'open, the same path without the 150', 1);
    { heard from the doorway's portal (ResolveOrigin's spatializedOrigin) }
    Game.SoundPathDistance(RoomB, Eye, FirstPortal);
    CheckEquals(Door1.Portals[0], FirstPortal, 'room B is heard through the door''s portal');
    Game.SoundPathDistance(Eye + Vector3(10, 0, 0), Eye, FirstPortal);
    CheckEquals(-1, FirstPortal, 'one area: no portal');
    { any sound in room B plays from the portal's direction, as far away
      as its way through the portals }
    Heard := Game.ResolveSoundOrigin(RoomB, Eye, FirstPortal, Open);
    CheckEquals(Door1.Portals[0], FirstPortal, 'resolved through the door''s portal');
    CheckNear(Open, (Heard - Eye).Length, 'placed at the path''s distance', 1);
    Heard := Game.ResolveSoundOrigin(Eye + Vector3(10, 0, 0), Eye, FirstPortal, Open);
    CheckNear(10, (Heard - Eye).Length, 'one area: where it is', 0.01);
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ damage groups (idActor: "damage_zone head" "*head", "damage_scale head" 2,
  pain_head) and the gibs' smoke_trail }
{ idAI's "smokeParticleSystem" keys: blob_flyer_1 (monster_test_flyer)
  emits test_steam at its head joint, following it }
{ idMaterial's surface types and the mesh triangle a shot hits: they pick
  a wound's smoke_wound_<type> and mtr_wound_<type> }
{ idActor::SetupAttachments: test_walker_1's def_attach barrel spawns on
  its body joint, offset along its axis, and follows the joint }
{ An entity bound to another without a model (erebus3's death orb blades
  on their func_shaking) rides an empty anchor scene; the shaker shakes it;
  sys.rotateVector; Resurrection of Evil's setDamageCap }
procedure TestBindAnchorsAndD3xpEvents;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Anchor, Shaken: TD3BrushEntity;
  Rot0: TVector4;
  P: TVector3;
  M, Blob: TD3Monster;
  RemoveMe: TRemoveType;
  I: Integer;
  Changed: Boolean;

  procedure Step;
  begin
    Game.Update(0.1, D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0));
    RemoveMe := rtNone;
    Map.Update(0.1, RemoveMe);
  end;

begin
  { idAngles(pitch yaw roll).ToMat3 rows: forward, left, up }
  Check(PointsDistance(D3RotateVector(Vector3(1, 0, 0), Vector3(0, 90, 0)), Vector3(0, 1, 0)) < 0.001,
    'rotateVector: x by yaw 90 is y');
  Check(PointsDistance(D3RotateVector(Vector3(0, 1, 0), Vector3(0, 90, 0)), Vector3(-1, 0, 0)) < 0.001,
    'rotateVector: y (left) by yaw 90 is -x');
  Check(PointsDistance(D3RotateVector(Vector3(1, 0, 0), Vector3(90, 0, 0)), Vector3(0, 0, -1)) < 0.001,
    'rotateVector: x by pitch 90 is down');
  Check(PointsDistance(D3RotateVector(Vector3(0, 0, 1), Vector3(0, 0, 90)), Vector3(0, -1, 0)) < 0.001,
    'rotateVector: up by roll 90 is -y');

  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for bind anchors');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Anchor := Map.FindBrush('shaker_1');
    Shaken := Map.FindBrush('shaken_1');
    Check(Anchor <> nil, 'shaker_1 (no model, shaken_1 bound to it) gets an anchor scene');
    Check(Shaken <> nil, 'shaken_1 is built');
    if (Anchor = nil) or (Shaken = nil) then
      Exit;
    Rot0 := Shaken.Scene.Rotation;
    Changed := False;
    for I := 1 to 4 do
    begin
      Step;
      if Abs(Shaken.Scene.Rotation.W - Rot0.W) > 0.01 then
        Changed := True;
    end;
    Check(Changed, 'the shaker turns shaken_1');
    P := CgeToD3(Shaken.Scene.WorldTranslation);
    Check(PointsDistance(P, Vector3(400, 100, 200)) < 0.5, 'shaken_1 stays at its place: ' + P.ToString);
    { the anchor moves: what is bound to it goes with it }
    Anchor.Scene.Translation := Anchor.Scene.Translation + D3ToCge(Vector3(0, 0, 16));
    Step;
    P := CgeToD3(Shaken.Scene.WorldTranslation);
    Check(Abs(P.Z - 216) < 0.5, 'shaken_1 rides its anchor up: ' + P.ToString);

    { setDamageCap: a hit leaves at least the cap }
    Blob := nil;
    for M in Game.Monsters do
      if (Blob = nil) and (M.Model.Entity.Name = 'blob_1') then
        Blob := M;
    Check(Blob <> nil, 'blob_1 for the damage cap');
    if Blob <> nil then
    begin
      Blob.HasDamageCap := True;
      Blob.DamageCap := 30;
      Game.DamageMonster(Blob, 1000, 'damage_test_hurt', TVector3.Zero);
      CheckEquals(30, Blob.Health, 'the damage cap keeps blob_1 at 30');
      Check(Blob.State <> msDead, 'blob_1 lives at its damage cap');
      Blob.HasDamageCap := False;
      Game.DamageMonster(Blob, 1000, 'damage_test_hurt', TVector3.Zero);
      Check(Blob.State = msDead, 'without the cap it dies');
    end;
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestAttachments;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  ME: TD3ModelEntity;
  B: TD3BrushEntity;
  Body, Expected, Before: TVector3;
  RemoveMe: TRemoveType;
  I: Integer;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for attachments');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    ME := Map.FindModelEntity('test_walker_1');
    B := Map.FindBrush('test_walker_1_def_attach');
    Check((ME <> nil) and (B <> nil), 'test_walker_1 holds its def_attach barrel');
    if (ME = nil) or (B = nil) then
      Exit;
    Check(ME.Instance.JointPosition('body', Body), 'test_walker_1 has a body joint');
    { its origin 0 -20 0 along the walker's axis (angle 0: Doom 3's -y) }
    Expected := CgeToD3(ME.Instance.Scene.LocalToWorld(Body)) + Vector3(0, -20, 0);
    Check(PointsDistance(CgeToD3(B.Scene.WorldTranslation), Expected) < 1,
      Format('the barrel is 20 right of the body joint (%s, expected %s)',
        [CgeToD3(B.Scene.WorldTranslation).ToString, Expected.ToString]));
    { the walker moves: the barrel goes with it }
    Before := CgeToD3(B.Scene.WorldTranslation);
    ME.Holder.Translation := ME.Holder.Translation + D3ToCge(Vector3(0, 40, 0));
    for I := 1 to 3 do
    begin
      Game.Update(0.1, D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0));
      RemoveMe := rtNone;
      Map.Update(0.1, RemoveMe);
    end;
    Check(Abs(CgeToD3(B.Scene.WorldTranslation).Y - Before.Y - 40) < 2,
      Format('the barrel follows the walker (%s, from %s)', [CgeToD3(B.Scene.WorldTranslation).ToString, Before.ToString]));
    { hidden with it }
    ME.Holder.Exists := False;
    Game.Update(0.1, D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Check(B.Hidden, 'the barrel hides with the walker');
    ME.Holder.Exists := True;
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestWoundSurfaceTypes;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  M: TD3Material;
  ME: TD3ModelEntity;
  Body, Hit: TVector3;
  MaterialName: String;
begin
  M := Decls.ParseMaterial('test/inline_ricochet', 'ricochet' + LineEnding + '{ blend diffusemap map a.tga }');
  try
    CheckEquals('ricochet', M.SurfaceType, 'surface type ricochet');
  finally
    M.Free;
  end;
  M := Decls.ParseMaterial('test/inline_surftype', 'surftype12' + LineEnding + '{ blend diffusemap map a.tga }');
  try
    CheckEquals('surftype12', M.SurfaceType, 'surface type surftype12');
  finally
    M.Free;
  end;
  M := Decls.ParseMaterial('test/inline_notype', '{ blend diffusemap map a.tga }');
  try
    CheckEquals('', M.SurfaceType, 'no surface type');
  finally
    M.Free;
  end;
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  try
    Check(Map.LoadMap('testmap'), 'load testmap for mesh hits');
    ME := Map.FindModelEntity('blob_1');
    Check((ME <> nil) and (ME.Instance <> nil), 'blob_1 has an md5 instance');
    if (ME = nil) or (ME.Instance = nil) then
      Exit;
    Check(ME.Instance.JointPosition('body', Body), 'blob_1 has a body joint');
    Check(ME.Instance.MaterialHit(Body + Vector3(200, 0, 0), Vector3(-1, 0, 0), 400, MaterialName, Hit),
      'a ray through the body hits the mesh');
    CheckEquals('models/test/blob', MaterialName, 'the body''s material');
    Check(Hit.X > Body.X, 'the hit is on the near side');
    Check(not ME.Instance.MaterialHit(Body + Vector3(200, 0, 0), Vector3(1, 0, 0), 400, MaterialName, Hit),
      'a ray away from the body hits nothing');
  finally
    FreeAndNil(World);
  end;
end;

procedure TestSmokeParticleSystems;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Em: TD3ParticleEmitter;
  I: Integer;
  Head: TVector3;
  ME: TD3ModelEntity;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for smoke particle systems');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Game.Update(0.1, D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Em := nil;
    for I := 0 to Game.Emitters.Count - 1 do
      if Game.Emitters[I].Name = 'smokeParticleSystem test_steam of blob_flyer_1' then
        Em := Game.Emitters[I];
    Check(Em <> nil, 'blob_flyer_1 emits its smokeParticleSystem');
    ME := Map.FindModelEntity('blob_flyer_1');
    Check(ME <> nil, 'blob_flyer_1 is a model');
    if (Em = nil) or (ME = nil) then
      Exit;
    Check(Em.Enabled, 'the smoke is on while the monster shows');
    Check(ME.Instance.JointPosition('head', Head), 'blob_flyer_1 has a head joint');
    Head := CgeToD3(ME.Instance.Scene.LocalToWorld(Head));
    Check(PointsDistance(Em.Origin, Head) < 1, Format('the smoke is at the head joint (%.1f away)',
      [PointsDistance(Em.Origin, Head)]));
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestHitLocations;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Mon: TD3Monster;
  P: TVector3;
  Health0, I, J, Debris0: Integer;
  Trails, Flying: Integer;
  TrailsAlive: Boolean;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for hit locations');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Mon := nil;
    for I := 0 to Game.Monsters.Count - 1 do
      if Game.Monsters[I].Model.Entity.Name = 'blob_1' then
        Mon := Game.Monsters[I];
    Check(Mon <> nil, 'blob_1 is a monster');
    if Mon = nil then
      Exit;
    { a hit at its head joint: twice the damage, pain_head }
    Check(Mon.Model.Instance.JointPosition('head', P), 'blob_1 has a head joint');
    P := Mon.Model.Instance.Scene.LocalToWorld(P);
    Health0 := Mon.Health;
    Game.DamageMonsterAt(Mon, 10, '', Vector3(1, 0, 0), P, True);
    CheckEquals('head', Mon.LastHitZone, 'hit in the head group');
    CheckEquals(Health0 - 20, Mon.Health, 'damage_scale head 2');
    CheckEquals('pain_head', Mon.PainAnimName, 'its pain_head anim');
    { a hit at its body joint: no group, plain damage and pain }
    Check(Mon.Model.Instance.JointPosition('body', P), 'blob_1 has a body joint');
    P := Mon.Model.Instance.Scene.LocalToWorld(P);
    Health0 := Mon.Health;
    Game.DamageMonsterAt(Mon, 10, '', Vector3(1, 0, 0), P, True);
    CheckEquals('', Mon.LastHitZone, 'the body is in no group');
    CheckEquals(Health0 - 10, Mon.Health, 'plain damage');
    CheckEquals('pain', Mon.PainAnimName, 'plain pain');
    { no hit point (splash): plain }
    Health0 := Mon.Health;
    Game.DamageMonster(Mon, 10, '', Vector3(1, 0, 0));
    CheckEquals(Health0 - 10, Mon.Health, 'no hit point: plain damage');
    { gibbed: its gibs trail smoke_trail }
    Debris0 := Game.Brass.Count;
    Game.DamageMonster(Mon, 200, 'damage_test_gib', Vector3(0, 1, 0));
    Trails := 0;
    for I := Debris0 to Game.Brass.Count - 1 do
      if Game.Brass[I].Trail <> nil then
        Inc(Trails);
    CheckEquals(Game.Brass.Count - Debris0, Trails, 'every gib trails its smoke_trail');
    Check(Trails > 0, 'gibs flew');
    { test_blood has 1 cycle and ends after 0.6 s: the emitter must stay
      while a flying gib points at it (it was freed, and the gib's
      destructor wrote into the freed emitter) }
    TrailsAlive := True;
    Flying := 0;
    { one thrown up in room B: in the air for about a second }
    Check(Game.SpawnDebris(Decls.EntityDef('item_test_gib'), D3ToCge(Vector3(420, -250, 60)),
      Vector3(0, 400, 0), TVector3.Zero, 0, 0) <> nil, 'a gib thrown up');
    for J := 1 to 80 do
    begin
      Game.Update(0.05, P + Vector3(0, PlayerEyeHeight, 0));
      for I := 0 to Game.Brass.Count - 1 do
        if Game.Brass[I].Trail <> nil then
        begin
          if J * 0.05 > 0.65 then
            Inc(Flying);
          if Game.Emitters.IndexOf(Game.Brass[I].Trail) < 0 then
            TrailsAlive := False;
        end;
    end;
    Check(TrailsAlive, 'a gib''s trail emitter lives as long as the gib points at it');
    Trails := 0;
    for I := 0 to Game.Emitters.Count - 1 do
      if Pos('smoke_trail', Game.Emitters[I].Name) > 0 then
        Inc(Trails);
    CheckEquals(0, Trails, 'the trails are freed once the gibs rest or go');
    Check(Flying > 0, 'a gib was still flying after its trail''s particles ended');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ moveables pushed by shots (idProjectile::Collide: the damage def's
  "push" as an impulse, speed change push / mass) }
procedure TestMoveablePush;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Mov: TD3Moveable;
  Start, Far: TVector3;
  I: Integer;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for pushes');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Far := D3ToCge(Vector3(-200, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Mov := Game.MoveableOf(Game.FindEntity('moveable_barrel_1'));
    Check(Mov <> nil, 'moveable_barrel_1 is a moveable');
    if Mov = nil then
      Exit;
    CheckNear(100, Mov.Mass, 'mass 100 by default');
    Check(Mov.AtRest, 'at rest');
    Start := Mov.Origin;
    Check(not Game.PushMoveableAt(D3ToCge(Vector3(-200, -200, 50)), Vector3(5000, 0, 0)), 'nothing to push there');
    { the fists' damage def pushes 20000 }
    Check(Game.PushMoveableAt(Mov.Brush.Scene.BoundingBox.Center, D3ToCge(Vector3(20000, 0, 0))), 'a hit pushes it');
    CheckNear(200, Mov.Velocity.X, '20000 / mass 100: 200 units per second', 0.01);
    Check(not Mov.AtRest, 'moving');
    for I := 1 to 10 do
      Game.Update(0.05, Far);
    Check(Mov.Origin.X - Start.X > 5, Format('it slid along the shot (%.1f)', [Mov.Origin.X - Start.X]));
    { a splash (RadiusPush): away from the explosion and up }
    for I := 1 to 40 do
      Game.Update(0.05, Far);
    Check(Mov.AtRest, 'at rest again');
    Game.PushMoveablesInRadius(Mov.Brush.Scene.BoundingBox.Center + D3ToCge(Vector3(0, -30, 0)), 100, 10000);
    Check(Mov.Velocity.Y > 0, 'pushed away from the explosion');
    Check(Mov.Velocity.Z > 0, 'and up');

    { monsterclip: the strip at x = -40 (y -256..-80) stops monsters, not
      the player; the player's playerclip wall (y = 0, x < -120) the
      other way round }
    Check(Game.MonsterSegmentCollision(D3ToCge(Vector3(-60, -150, 30)), D3ToCge(Vector3(-20, -150, 30))),
      'monster clip blocks monsters');
    Check(not Map.World.WorldSegmentCollision(D3ToCge(Vector3(-60, -150, 30)), D3ToCge(Vector3(-20, -150, 30))),
      'monster clip lets the player through');
    Check(Map.World.WorldSegmentCollision(D3ToCge(Vector3(-200, -20, 30)), D3ToCge(Vector3(-200, 20, 30))),
      'player clip blocks the player');
    Check(not Game.MonsterSegmentCollision(D3ToCge(Vector3(-200, -20, 30)), D3ToCge(Vector3(-200, 20, 30))),
      'player clip lets monsters through');
    Check(Map.WorldCollision.Collides and not Map.MonsterCollision.Collides, 'the player''s collision restored');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ The smaller entity classes (doom3world_entities.inc): exploding barrels,
  a pane that shatters, a damagable, a lift, a force field, an explosion }
{ idMover::Event_PartBlocked: a mover with "damage" crushes a monster it
  moves into (delta1's reactor ring kills monster_flying_lostsoul_28) }
procedure TestMoverCrush;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Door: TD3Mover;
  Blob, Other: TD3Monster;
  M: TD3Mover;
  I: Integer;
  Far, DoorCenter: TVector3;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the mover crush');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Door := nil;
    for M in Game.Movers do
      if M.Brush.Entity.Name = 'door_1' then
        Door := M;
    Blob := nil;
    Other := nil;
    for I := 0 to Game.Monsters.Count - 1 do
      if Game.Monsters[I].Model.Entity.Name = 'blob_1' then
        Blob := Game.Monsters[I]
      else
      if Game.Monsters[I].Model.Entity.Name = 'blob_ranged_1' then
        Other := Game.Monsters[I];
    Check((Door <> nil) and (Blob <> nil) and (Other <> nil), 'door_1, blob_1 and blob_ranged_1');
    if (Door = nil) or (Blob = nil) or (Other = nil) then
      Exit;
    { the key is read at the first update; NoTouch: blob_1 in the doorway
      doesn't open the doors of the team (door_1, door_2) itself }
    Door.Brush.Entity.SetValue('damage', '1000');
    for M in Game.Movers do
      M.NoTouch := True;
    Far := D3ToCge(Vector3(-200, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Far);
    Check(Blob.State <> msDead, 'blob_1 alive before the door moves');
    { blob_1 in the doorway, where the door slides up through it }
    DoorCenter := Door.Brush.Scene.BoundingBox.Center;
    Blob.Model.Holder.Translation := Vector3(DoorCenter.X, DoorCenter.Y - 20, DoorCenter.Z);
    for I := 1 to 3 do
      Game.Update(0.05, Far);
    Check(Blob.State <> msDead, 'a mover that doesn''t move crushes nothing');
    Game.Activate(Game.FindEntity('door_1'));
    for I := 1 to 10 do
      Game.Update(0.05, Far);
    Check(Blob.State = msDead, 'the opening door crushed blob_1');
    Check(Other.State <> msDead, 'blob_ranged_1, away from the door, lives');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestTriggerShapes;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  T, Frame, Named, NoClient, Once: TD3Trigger;
  Blob: TD3Monster;
  I: Integer;
  Far, C: TVector3;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the trigger shapes');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Frame := nil;
    Named := nil;
    NoClient := nil;
    for T in Game.Triggers do
      if T.Entity.Name = 'trigger_frame_1' then
        Frame := T
      else
      if T.Entity.Name = 'trigger_name_1' then
        Named := T
      else
      if T.Entity.Name = 'trigger_noclient_1' then
        NoClient := T;
    Blob := nil;
    for I := 0 to Game.Monsters.Count - 1 do
      if Game.Monsters[I].Model.Entity.Name = 'blob_1' then
        Blob := Game.Monsters[I];
    Check((Frame <> nil) and (Named <> nil) and (NoClient <> nil) and (Blob <> nil),
      'trigger_frame_1, trigger_name_1, trigger_noclient_1 and blob_1');
    if (Frame = nil) or (Named = nil) or (NoClient = nil) or (Blob = nil) then
      Exit;

    { a volume of several brushes: touched where a brush is, not in the
      middle of their bounds }
    CheckEquals(2, Length(Frame.Parts), 'the frame''s two brushes');
    C := D3ToCge(Vector3(420, -320, 200));
    Check(Frame.Box.Collision(Box3DAroundPoint(C, 8)), 'the frame''s bounds take its middle in');
    Check(not Frame.Touches(Box3DAroundPoint(C, 8)), 'its middle touches nothing');
    Check(not Frame.ContainsPoint(C), 'its middle isn''t in it');
    Check(Frame.Touches(Box3DAroundPoint(D3ToCge(Vector3(456, -320, 200)), 8)), 'its east brush');
    Check(Frame.ContainsPoint(D3ToCge(Vector3(384, -320, 200))), 'a point in its west brush');

    { idTrigger_Multi's touchClient / touchOther, idTrigger_EntityName }
    Check(NoClient.TouchOther and not NoClient.TouchClient, 'noClient: others touch it, not the player');
    Check(Frame.TouchClient and not Frame.TouchOther, 'a plain trigger: only the player');
    { in room B, under the volumes (blob_1 behind the closed door would be
      dormant, and a dormant monster touches nothing) }
    Far := D3ToCge(Vector3(420, -150, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Far);
    { the player's body in each volume (feet at z 170) }
    Game.Update(0.05, D3ToCge(Vector3(520, -330, 170)) + Vector3(0, PlayerEyeHeight, 0));
    Check(not Named.Disabled, 'the player doesn''t fire blob_1''s trigger_entityname');
    Game.Update(0.05, D3ToCge(Vector3(600, -330, 170)) + Vector3(0, PlayerEyeHeight, 0));
    Check(not NoClient.Disabled, 'the player doesn''t fire a noClient trigger');
    Game.Update(0.05, Far);
    { blob_1 moved into them fires them }
    Blob.Model.Holder.Translation := D3ToCge(Vector3(520, -330, 190));
    Game.Update(0.05, Far);
    Check(Named.Disabled, 'blob_1 moving into its trigger_entityname fires it');
    Check(not NoClient.Disabled, 'not the noClient one, away from it');
    Blob.Model.Holder.Translation := D3ToCge(Vector3(600, -330, 190));
    Game.Update(0.05, Far);
    Check(NoClient.Disabled, 'blob_1 moving into the noClient trigger fires it');

    { a long frame's move across trigger_once_1 (x 306..354): touched on
      the way, as Doom 3's tics would, though neither end touches it (a
      jump of over 256 is a teleport, not swept) }
    Once := nil;
    for T in Game.Triggers do
      if T.Entity.Name = 'trigger_once_1' then
        Once := T;
    Check(Once <> nil, 'trigger_once_1');
    if Once = nil then
      Exit;
    Game.Update(0.05, D3ToCge(Vector3(-100, -200, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Game.Update(0.05, D3ToCge(Vector3(200, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Check(not Once.Disabled, 'trigger_once_1 not touched west of it');
    Game.Update(0.3, D3ToCge(Vector3(456, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Check(Once.Disabled, 'a long frame''s move across trigger_once_1 fires it');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

procedure TestMiscEntities;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  B1, B2, Glass, Dmg: TD3MiscEntity;
  Plat, Mover: TD3Mover;
  Far, Eye: TVector3;
  I, Before, HealthBefore: Integer;
  HazardWhat: String;
  H, QuakeNext: Single;
  Quake: TD3MiscEntity;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the smaller entity classes');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Far := D3ToCge(Vector3(-200, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Far);

    { idExplodingBarrel: 20 health; its splash sets the next one off }
    B1 := Game.MiscOf(Game.FindEntity('barrel_exp_1'));
    B2 := Game.MiscOf(Game.FindEntity('barrel_exp_2'));
    Check((B1 <> nil) and (B2 <> nil), 'the exploding barrels spawned');
    if (B1 = nil) or (B2 = nil) then
      Exit;
    Check(B1.Kind = ekBarrel, 'an exploding barrel');
    CheckEquals(20, B1.Health, 'barrel health');
    { the fighting bot's hazards: by a barrel that can explode, in a hurt
      volume that is on }
    Check(Game.HazardAt(D3ToCge(Vector3(800, -60, 96)), 0, HazardWhat), 'a hazard 80 from a barrel');
    CheckEquals('barrel_exp_1', HazardWhat, 'the barrel');
    Check(not Game.HazardAt(D3ToCge(Vector3(600, -60, 96)), 0, HazardWhat), 'none 280 away');
    Check(Game.HazardAt(D3ToCge(Vector3(640, -260, 0)), 0, HazardWhat), 'a hazard in trigger_hurt_1');
    CheckEquals('trigger_hurt_1', HazardWhat, 'the hurt volume');
    Check(not Game.HazardAt(D3ToCge(Vector3(420, -250, 0)), 0, HazardWhat), 'none in room B''s middle');
    Check(Game.HazardAt(D3ToCge(Vector3(420, -250, 0)), 300, HazardWhat), 'one within a margin of 300');
    Check(Game.MoveableOf(B1.Entity) <> nil, 'an exploding barrel is a moveable');
    Check(not Game.DamageMiscAt(D3ToCge(Vector3(-200, -200, 50)), 10, 'damage_test_hurt'), 'nothing to damage there');
    Check(Game.DamageMiscAt(B1.Brush.Scene.BoundingBox.Center, 10, 'damage_test_hurt'), 'a shot hits the barrel');
    CheckEquals(10, B1.Health, 'barrel health after a shot');
    Check(not B1.Dead, 'the barrel is whole');
    Game.DamageMiscAt(B1.Brush.Scene.BoundingBox.Center, 10, 'damage_test_hurt');
    Check(B1.Dead and B1.Brush.Hidden, 'the barrel exploded');
    Check(not B2.Dead, 'the next barrel explodes a moment later');
    for I := 1 to 12 do
      Game.Update(0.05, Far);
    Check(B2.Dead and B2.Brush.Hidden, 'the chain reaction');
    Check(not Game.HazardAt(D3ToCge(Vector3(800, -60, 96)), 0, HazardWhat), 'no hazard once the barrels exploded');

    { idBrittleFracture: breaks at the first damage }
    Glass := Game.MiscOf(Game.FindEntity('glass_1'));
    Check(Glass <> nil, 'the pane spawned');
    if Glass <> nil then
    begin
      Check(not Glass.Dead, 'the pane is out of the barrels'' splash (radius 100)');
      Game.DamageMiscAt(Glass.Brush.Scene.BoundingBox.Center, 5, 'damage_test_hurt');
      Check(Glass.Dead and Glass.Brush.Hidden, 'the pane shattered');
      { into shards (one scene) that fall and go in 5 s }
      CheckEquals(1, Game.ShatterCount, 'the pane''s shards');
      Check(Game.ShardCount > 20, Format('cut into small shards (%d)', [Game.ShardCount]));
      H := Game.ShardMeanHeight;
      for I := 1 to 10 do
        Game.Update(0.05, Far);
      Check(Game.ShardMeanHeight < H - 10, 'the shards fall');
      for I := 1 to 100 do
        Game.Update(0.05, Far);
      CheckEquals(0, Game.ShatterCount, 'the shards are gone after 5 s');
      Check(Game.EntityRemoved('glass_1'), 'the pane goes with its last shard (idBrittleFracture::Think)');
    end;

    { idDamagable: its target each time its health is gone, "count" times }
    Dmg := Game.MiscOf(Game.FindEntity('damagable_1'));
    Check(Dmg <> nil, 'the damagable spawned');
    if Dmg <> nil then
    begin
      for I := 1 to 4 do
        Game.Update(0.05, Far);
      Dmg.Health := 10;
      Before := Game.ActivationCount;
      Game.DamageMiscAt(Dmg.Brush.Scene.BoundingBox.Center, 10, 'damage_test_hurt');
      Game.Update(0.05, Far);
      Check(Game.ActivationCount > Before, 'the damagable fired its target');
      Check(not Dmg.Dead, 'the damagable breaks twice');
      CheckEquals(10, Dmg.Health, 'its health is back');
      for I := 1 to 4 do
        Game.Update(0.05, Far);
      Game.DamageMiscAt(Dmg.Brush.Scene.BoundingBox.Center, 10, 'damage_test_hurt');
      Check(Dmg.Dead, 'the damagable is used up');
    end;

    { idPlat: rests 48 below, up in a second when stood on, back after a
      second }
    Plat := nil;
    for Mover in Game.Movers do
      if Mover.Brush.Entity.Name = 'plat_1' then
        Plat := Mover;
    Check(Plat <> nil, 'the plat spawned');
    if Plat <> nil then
    begin
      CheckNear(0, Plat.Brush.Scene.Translation.Y, 'the plat rests at the bottom', 0.01);
      Eye := Plat.TriggerBox.Center;
      for I := 1 to 24 do
        Game.Update(0.05, Eye);
      CheckNear(48, Plat.Brush.Scene.Translation.Y, 'the plat went up', 0.01);
      for I := 1 to 60 do
        Game.Update(0.05, Far);
      CheckNear(0, Plat.Brush.Scene.Translation.Y, 'the plat came back', 0.01);
    end;

    { idForceField: off until activated, then what is in it goes up at 400 }
    Eye := D3ToCge(Vector3(600, 340, 10)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Eye);
    CheckNear(0, Game.KnockbackVelocity.Z, 'the force field is off', 0.01);
    Game.Activate(Game.FindEntity('forcefield_1'));
    Game.Update(0.05, Eye);
    CheckNear(400, Game.KnockbackVelocity.Z, 'the force field throws the player up', 0.01);
    Game.Activate(Game.FindEntity('forcefield_1'));

    { idExplodable: radius damage when activated }
    Eye := D3ToCge(Vector3(680, 300, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Eye);
    HealthBefore := Game.Health;
    Game.Activate(Game.FindEntity('explosion_1'));
    Check(Game.Health < HealthBefore, Format('the explosion hurt the player (%d -> %d)', [HealthBefore, Game.Health]));

    { idTarget_GiveSecurity, idTarget_EnableStamina, idEarthQuake }
    Game.Activate(Game.FindEntity('security_1'));
    CheckEquals('Test Access', Game.Security, 'security clearance');
    Game.Activate(Game.FindEntity('stamina_off_1'));
    Check(Game.StaminaDisabled, 'stamina off');
    Before := Game.ActivationCount;
    Game.Activate(Game.FindEntity('quake_1'));
    Check(Game.ActivationCount > Before, 'the earthquake was activated');

    { idEarthQuake without "triggered": it quakes by itself every "wait"
      seconds (the first "wait" after the spawn); an activation switches it
      off, the next one on again (caverns1's func_earthquake_4) }
    Quake := Game.MiscOf(Game.FindEntity('quake_random_1'));
    Check((Quake <> nil) and Quake.On and not Quake.Disabled, 'the random earthquake runs by itself');
    QuakeNext := Quake.NextTime;
    Check(QuakeNext > 0, 'its next quake is set');
    if Game.Time < 3 then
      CheckNear(3, QuakeNext, 'its first quake is 3 s after the spawn', 0.01);
    while Game.Time < QuakeNext + 0.05 do
      Game.Update(0.05, Eye);
    CheckNear(QuakeNext + 3, Quake.NextTime, 'it quaked and waits 3 s for the next', 0.06);
    Game.Activate(Game.FindEntity('quake_random_1'));
    Check(Quake.Disabled, 'an activation switches it off');
    QuakeNext := Quake.NextTime;
    while Game.Time < QuakeNext + 0.5 do
      Game.Update(0.05, Eye);
    CheckNear(QuakeNext, Quake.NextTime, 'switched off, it doesn''t quake', 0.001);
    Game.Activate(Game.FindEntity('quake_random_1'));
    Check(not Quake.Disabled, 'the next activation switches it on');
    CheckNear(Game.Time + 3, Quake.NextTime, 'on again, the next quake is 3 s later', 0.06);
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ idEntity::BindToJoint: crate_1 on blob_1's body joint }
procedure TestBindToJoint;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Blob: TD3ModelEntity;
  Crate: TCastleTransform;
  Start, BlobStart: TVector3;
  Far: TVector3;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for bindToJoint');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Far := D3ToCge(Vector3(-200, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Blob := Map.FindModelEntity('blob_1');
    Check(Blob <> nil, 'blob_1 exists');
    Check(Map.FindBrush('crate_1') <> nil, 'crate_1 exists');
    if (Blob = nil) or (Map.FindBrush('crate_1') = nil) then
      Exit;
    Crate := Map.FindBrush('crate_1').Scene;
    Check(not Game.BindToJoint(Crate, Blob, 'no_such_joint', True), 'no such joint: not bound');
    Check(Game.BindToJoint(Crate, Blob, 'body', True), 'bound to the body joint');
    Game.Update(0.05, Far);
    Start := Crate.Translation;
    BlobStart := Blob.Holder.Translation;
    { the blob moves: the crate rides at its joint }
    Blob.Holder.Translation := BlobStart + D3ToCge(Vector3(100, 0, 0));
    Game.Update(0.05, Far);
    CheckNear(100, CgeToD3(Crate.Translation - Start).X, 'it follows the joint', 2);
    { not oriented: the joint's position, the model's axis }
    Blob.Holder.Translation := BlobStart;
    Game.Update(0.05, Far);
    Check(Game.BindToJoint(Crate, Blob, 'body', False), 'bound by position only');
    Start := Crate.Translation;
    Blob.Holder.Translation := BlobStart + D3ToCge(Vector3(0, 50, 0));
    Game.Update(0.05, Far);
    CheckNear(50, CgeToD3(Crate.Translation - Start).Y, 'it follows the joint''s position', 2);
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ func_elevator (idElevator): slider_1 made an elevator for the test, door_2
  (team tunnel with door_1) its inner door }
procedure TestElevator;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  E: TD3MapEntity;
  El: TD3Elevator;
  Door2: TD3Mover;
  Far, Start, DoorStart: TVector3;
  I: Integer;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Far);
      T := T + 0.05;
    end;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for the elevator');
    E := nil;
    for I := 0 to Map.MapFile.Entities.Count - 1 do
      if Map.MapFile.Entities[I].Name = 'slider_1' then
        E := Map.MapFile.Entities[I];
    Check(E <> nil, 'slider_1 exists');
    if E = nil then
      Exit;
    Start := E.Origin;
    E.SetValue('classname', 'func_elevator');
    E.SetValue('floorPos_1', Format('%g %g %g', [Start.X, Start.Y, Start.Z], DefaultFormatSettings));
    E.SetValue('floorPos_2', Format('%g %g %g', [Start.X, Start.Y, Start.Z + 64], DefaultFormatSettings));
    E.SetValue('move_time', '1');
    E.SetValue('innerdoor', 'door_2');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    { far from the doors' triggers }
    Far := D3ToCge(Vector3(-200, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    CheckEquals(1, Game.Elevators.Count, 'one elevator');
    El := Game.Elevators[0];
    CheckEquals(2, Length(El.Floors), 'two floors');
    Door2 := nil;
    for I := 0 to Game.Movers.Count - 1 do
      if Game.Movers[I].Brush.Entity.Name = 'door_2' then
        Door2 := Game.Movers[I];
    Check(Door2 <> nil, 'door_2 is a door');
    if Door2 = nil then
      Exit;
    { it starts at floor 1 (its "floor"), opens its inner door there }
    Step(0.5);
    CheckEquals(1, El.CurrentFloor, 'at floor 1');
    Check(El.State = esIdle, 'idle at floor 1');
    Check(Door2.State in [dsOpening, dsOpen], 'the inner door opens on arrival');
    Check(not Door2.Disabled, 'the inner door is enabled at a floor');
    { changefloor with the inner door open: posted again 0.5 s later (like
      Doom 3), until the door shuts by itself ("wait") }
    Game.ElevatorChangeFloor(El, 2);
    Check(El.RetryAt >= 0, 'changefloor waits for the open inner door');
    Check(El.State = esIdle, 'still idle meanwhile');
    Step(6);
    { then it closes the doors (disabled) and goes }
    Check(El.State in [esMoving, esIdle], 'it moved once the door shut');
    Step(3);
    CheckEquals(2, El.CurrentFloor, 'the posted changefloor reached floor 2');
    { back to floor 1 with the door shut: at once }
    Step(5);
    Check(Door2.State = dsClosed, 'the inner door shut by itself');
    Game.ElevatorChangeFloor(El, 1);
    Step(0.05);
    Check(El.State in [esWaitingOnDoors, esMoving], 'changefloor with the door shut goes at once');
    Check(Door2.Disabled, 'the doors are disabled while it goes');
    Step(2);
    CheckEquals(1, El.CurrentFloor, 'back at floor 1');
    Step(5);
    DoorStart := Door2.Brush.Scene.Translation;
    Game.ElevatorChangeFloor(El, 2);
    Step(2.5);
    CheckEquals(2, El.CurrentFloor, 'at floor 2');
    Check(El.State = esIdle, 'idle at floor 2');
    CheckNear(Start.Z + 64, CgeToD3(Map.FindBrush('slider_1').Scene.Translation).Z, 'at floorPos_2', 0.1);
    Check(Door2.State in [dsOpening, dsOpen], 'the inner door opens at floor 2');
    { the inner door rode up with it }
    Step(3);
    CheckNear(64, CgeToD3(Door2.Brush.Scene.Translation - DoorStart).Z, 'the inner door rode up 64', 0.1);
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ func_bobbing / func_pendulum motion: idExtrapolate DECELSINE | NOSTOP }
procedure TestBobbingAndPendulum;
var
  B: TD3BrushEntity;
  M: TD3Mover;
begin
  B := TD3BrushEntity.Create;
  M := TD3Mover.Create;
  try
    B.Scene := TD3Scene.Create(nil);
    M.Brush := B;
    { cpu's seneca_func_bobbing_13: height 4, speed 4, phase 0.2 }
    M.Kind := mkBobbing;
    M.Duration := 2;
    M.Phase := 0.2;
    M.BobDelta := Vector3(0, 0, 8);
    M.Update(0.1);
    CheckNear(0, CgeToD3(B.Scene.Translation).Z, 'bobbing waits for its phase');
    M.Update(2.1);
    CheckNear(8 * 2 * Sqrt(0.5), CgeToD3(B.Scene.Translation).Z, 'bobbing top after a half period', 0.01);
    M.Update(4);
    CheckNear(-8 * 2 * Sqrt(0.5), CgeToD3(B.Scene.Translation).Z, 'bobbing bottom', 0.01);
    { a pendulum: 2 * speed 30, frequency 0.5 (duration 1 s) }
    M.Kind := mkPendulum;
    M.Time := 0;
    M.Phase := 0;
    M.Duration := 1;
    M.SwingSpeed := 60;
    M.BaseRotation := Vector4(0, 1, 0, 0);
    M.Update(1);
    CheckNear(DegToRad(60 * Sqrt(0.5)), Abs(B.Scene.Rotation.W), 'pendulum swing at its peak', 0.001);
    CheckNear(1, Abs(B.Scene.Rotation.X), 'it swings about its x axis', 0.001);
    { at rest (before its phase) without a base rotation: no NaN (hell1's
      func_pendulum_5 broke ray casts) }
    M.Time := 0;
    M.Phase := 10;
    M.Update(0.1);
    Check(not IsNan(B.Scene.Rotation.W) and not IsNan(B.Scene.Rotation.X), 'a pendulum at rest has a valid rotation');
    CheckNear(0, B.Scene.Rotation.W, 'and no angle');
  finally
    M.Free;
    B.Free;
  end;
end;

procedure TestMovers;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Door1, Door2, M: TD3Mover;
  DoorLight: TD3BrushEntity;
  LightStart: TVector3;
  I: Integer;
  Lock: TD3MapEntity;
  Far: TVector3;
  Box: TBox3D;
  Activations: Integer;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Map.SpawnModels := False;
    Check(Map.LoadMap('testmap'), 'load testmap for movers');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Door1 := nil;
    Door2 := nil;
    for M in Game.Movers do
      if M.Brush.Entity.Name = 'door_1' then
        Door1 := M
      else
      if M.Brush.Entity.Name = 'door_2' then
        Door2 := M;
    Check((Door1 <> nil) and (Door2 <> nil), 'door_1 and door_2 are movers');
    DoorLight := Map.FindBrush('door_light_1');
    Check(DoorLight <> nil, 'door_light_1 exists');
    if (Door1 = nil) or (Door2 = nil) or (DoorLight = nil) then
      Exit;

    { travel: the world box along the move direction minus lip; door_2 is
      rotated 90 degrees, so its 48 units long local y moves along x }
    CheckNear(112 - 8, Door1.Distance, 'door_1 distance (height - lip)');
    CheckNear(48 - 8, Door2.Distance, 'door_2 distance from its rotated box');

    { a hidden door's scene has an empty box (the full game's monorail,
      comm1, hell1 and enpro crashed spawning such doors): its model bounds
      stand in }
    Box := Game.MoverBounds(Door1.Brush);
    Door1.Brush.SetHidden(True);
    Check(Door1.Brush.Scene.BoundingBox.IsEmpty, 'a hidden scene has an empty box');
    Check(not Game.MoverBounds(Door1.Brush).IsEmpty, 'mover bounds of a hidden door');
    CheckNear(0, (Game.MoverBounds(Door1.Brush).Size - Box.Size).Length, 'the same size as shown', 0.01);
    Door1.Brush.SetHidden(False);
    CheckEquals('tunnel', Door2.Team, 'door_2 team');
    { the entityDef's keys are merged into the entity (none in the test def:
      func_door spawn defaults come from the code then) }
    CheckNear(3, Door2.Wait, 'door_2 default wait');

    { activating door_1 opens its team }
    Far := D3ToCge(Vector3(-200, -200, 0)) + Vector3(0, PlayerEyeHeight, 0);
    LightStart := DoorLight.Scene.Translation;
    { a door fires its targets when it is activated (idDoor::Event_Activate)
      and when it is fully open (idMover_Binary at position 2;
      mc_underground's invasion starts so) }
    Door1.Brush.Entity.SetValue('target', 'light_trig');
    Game.Activate(Door1.Brush.Entity);
    Activations := Game.ActivationCount;
    Check(Door2.State in [dsOpening, dsOpen], 'activating door_1 opens door_2 (team)');
    Game.Update(0.1, Far);
    CheckEquals(Activations + 1, Game.ActivationCount, 'activated: fires its target');
    CheckNear(1, Door1.Brush.Parms.Parms[7], 'activated: shaderParm7 is 1');
    for I := 2 to 10 do
      Game.Update(0.1, Far);
    Check(Door1.State = dsOpen, 'door_1 open after 1 s');
    CheckEquals(Activations + 2, Game.ActivationCount, 'door_1 fired its target once more, open');
    Door1.Brush.Entity.SetValue('target', '');

    { a trigger_relay with "wait" -1 fires once (idTrigger_Multi removes it) }
    Lock := TD3MapEntity.Create;
    try
      Lock.SetValue('classname', 'trigger_relay');
      Lock.SetValue('name', 'relay_once_test');
      Lock.SetValue('target', 'light_trig');
      Lock.SetValue('wait', '-1');
      Activations := Game.ActivationCount;
      Game.Activate(Lock);
      Game.Update(0.1, Far);
      Game.Activate(Lock);
      Game.Update(0.1, Far);
      { the relay twice, its target once }
      CheckEquals(Activations + 3, Game.ActivationCount, 'a wait -1 relay fires its targets once');
    finally
      Lock.Free;
    end;
    { the bound panel rides up with door_1 }
    CheckNear(LightStart.Y + Door1.Distance, DoorLight.Scene.Translation.Y,
      'door_light_1 follows door_1 (bind)');
    CheckNear(LightStart.X, DoorLight.Scene.Translation.X, 'door_light_1 stays above its spot');

    { both close after wait; then target_lock-like locking keeps them shut }
    for I := 1 to 50 do
      Game.Update(0.1, Far);
    Check((Door1.State = dsClosed) and (Door2.State = dsClosed), 'the team closes after wait');
    CheckNear(LightStart.Y, DoorLight.Scene.Translation.Y, 'door_light_1 back down');

    { a target_lock (made here: the test map has none) locks the whole team }
    Lock := TD3MapEntity.Create;
    try
      Lock.SetValue('classname', 'target_lock');
      Lock.SetValue('target', 'door_2');
      Lock.SetValue('locked', '1');
      Game.Activate(Lock);
      Check(Door1.Locked and Door2.Locked, 'target_lock locks the team');
      Game.Update(0.1, D3ToCge(Vector3(200, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
      Check(Door1.State = dsClosed, 'a locked door stays shut when the player comes near');
      Lock.SetValue('locked', '0');
      Game.Activate(Lock);
      Check(not Door1.Locked and not Door2.Locked, 'target_lock with locked 0 unlocks');
      Game.Update(0.1, D3ToCge(Vector3(200, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
      Check(Door1.State = dsOpening, 'unlocked: the player opens it');
    finally
      Lock.Free;
    end;

    { idDoor::Event_Activate on a locked door: "locked" 2 only unlocks,
      1 opens too; its buddy's shaderParm7 turns its lock lamp green }
    for I := 1 to 50 do
      Game.Update(0.1, Far);
    Door1.Brush.Entity.SetValue('buddy', 'door_light_1');
    Door1.Locked := True;
    Door2.Locked := True;
    Door1.LockKind := 2;
    CheckNear(0, DoorLight.Parms.Parms[7], 'the buddy''s shaderParm7 is 0 at first');
    Game.Activate(Door1.Brush.Entity);
    Check(not Door1.Locked and not Door2.Locked, 'locked 2: the activation unlocks the team');
    Check(Door1.State = dsClosed, 'locked 2: it stays shut');
    CheckNear(1, DoorLight.Parms.Parms[7], 'the buddy''s shaderParm7 is 1');
    Check(Pos('parm' + #9 + 'door_light_1' + #9 + '7' + #9 + '1', Game.SaveState('testmap')) > 0,
      'a save keeps the changed shader parameter');
    Door1.Brush.Entity.SetValue('buddy', '');
    Door1.Locked := True;
    Door2.Locked := True;
    Door1.LockKind := 1;
    { "toggle": open until the next activation }
    Door1.Toggle := True;
    Door2.Toggle := True;
    Game.Activate(Door1.Brush.Entity);
    Check(not Door1.Locked and (Door1.State = dsOpening), 'locked 1: the activation opens it');
    for I := 1 to 60 do
      Game.Update(0.1, Far);
    Check((Door1.State = dsOpen) and (Door2.State = dsOpen), 'toggle: still open after 6 s');
    Game.Activate(Door1.Brush.Entity);
    for I := 1 to 10 do
      Game.Update(0.1, Far);
    Check((Door1.State = dsClosed) and (Door2.State = dsClosed), 'toggle: shut by the next activation');
    Door1.Toggle := False;
    Door2.Toggle := False;
    { "continuous": opens by itself "wait" after it shut }
    Door1.Continuous := True;
    Door1.ActivateAt := Game.Time + 0.5;
    Game.Update(0.3, Far);
    Check(Door1.State = dsClosed, 'continuous: waits');
    Game.Update(0.3, Far);
    Check(Door1.State = dsOpening, 'continuous: opens by itself');
    for I := 1 to 48 do
      Game.Update(0.1, Far);
    Check((Door1.State = dsClosed) and (Door1.ActivateAt > Game.Time), 'continuous: shut, opens again later');
    Door1.Continuous := False;
    { an activation while it is open starts its wait again }
    Game.Activate(Door1.Brush.Entity);
    for I := 1 to 30 do
      Game.Update(0.1, Far);
    Game.Activate(Door1.Brush.Entity);
    for I := 1 to 20 do
      Game.Update(0.1, Far);
    Check(Door1.State = dsOpen, 'activated while open: waits again');

    { "requires": only with the item (by inv_name), "removeItem" takes it }
    for I := 1 to 50 do
      Game.Update(0.1, Far);
    Check(Door1.State = dsClosed, 'shut again');
    Door1.Requires := 'Test Keycard';
    Door1.RemoveItem := True;
    Game.Update(0.1, D3ToCge(Vector3(200, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Check(Door1.State = dsClosed, 'without the keycard it stays shut');
    Game.Carried.Add('Test Keycard');
    Game.Update(0.1, D3ToCge(Vector3(200, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
    Check(Door1.State = dsOpening, 'with the keycard the player opens it');
    CheckEquals(-1, Game.Carried.IndexOf('Test Keycard'), 'removeItem took the keycard');

    { func_rotating: activation stops and starts it }
    for M in Game.Movers do
      if M.Kind = mkRotating then
      begin
        Check(M.Running, 'spinner_1 starts on');
        Game.Activate(M.Brush.Entity);
        Check(not M.Running, 'activating spinner_1 stops it');
      end;
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ Environment probes' math (no OpenGL): cube map texel directions
  agree with the capture cameras, spherical harmonics of a uniform
  environment give its irradiance, the glossy blur keeps colors in place. }
procedure TestEnvProbes;

  function SolidFaces(const Size: Integer; const Colors: array of TVector3): TD3CubeImages;
  var
    Face: TD3CubeFace;
    X, Y: Integer;
  begin
    for Face := Low(TD3CubeFace) to High(TD3CubeFace) do
    begin
      Result[Face] := TRGBImage.Create(Size, Size);
      for Y := 0 to Size - 1 do
        for X := 0 to Size - 1 do
          Result[Face].Colors[X, Y, 0] := Vector4(Colors[Face], 1);
    end;
  end;

const
  Black: TVector3 = (X: 0; Y: 0; Z: 0);
  White: TVector3 = (X: 1; Y: 1; Z: 1);
  Red: TVector3 = (X: 1; Y: 0; Z: 0);
var
  Face: TD3CubeFace;
  Direction, Up, Side: TVector3;
  Faces, Blurred: TD3CubeImages;
  SH: TD3SH9;
begin
  for Face := Low(TD3CubeFace) to High(TD3CubeFace) do
  begin
    CubeFaceCamera(Face, Direction, Up);
    Side := TVector3.CrossProduct(Direction, Up);
    Check(TVector3.DotProduct(CubeTexelDirection(Face, 8, 8, 16), Direction) > 0.99,
      Format('env probes: face %d center is its camera direction', [Face]));
    Check(TVector3.DotProduct(CubeTexelDirection(Face, 8, 15, 16) -
      CubeTexelDirection(Face, 8, 0, 16), Up) > 1,
      Format('env probes: face %d rows go up', [Face]));
    Check(TVector3.DotProduct(CubeTexelDirection(Face, 15, 8, 16) -
      CubeTexelDirection(Face, 0, 8, 16), Side) > 1,
      Format('env probes: face %d columns go right', [Face]));
  end;

  { white all around: radiance 1, so the diffuse light is 1 for every normal }
  Faces := SolidFaces(8, [White, White, White, White, White, White]);
  try
    SH := ProjectSH9(Faces);
    CheckNear(4 * Pi * 0.282095, SH[0].X, 'env probes: SH band 0 of a white environment', 0.02);
    CheckNear(0, SH[1].X, 'env probes: no SH band 1 in a white environment');
    CheckVectorNear(White, SH9Irradiance(SH, Vector3(0, 1, 0)), 'env probes: white irradiance up', 0.02);
    CheckVectorNear(White, SH9Irradiance(SH, Vector3(-1, 0, 0)), 'env probes: white irradiance -X', 0.02);
  finally FreeCubeImages(Faces) end;

  { only +Y (up) is lit: surfaces facing up get more light than facing down }
  Faces := SolidFaces(8, [Black, Black, White, Black, Black, Black]);
  try
    SH := ProjectSH9(Faces);
    Check(SH9Irradiance(SH, Vector3(0, 1, 0)).X > 0.4,
      'env probes: a lit ceiling lights surfaces facing up');
    Check(SH9Irradiance(SH, Vector3(0, -1, 0)).X < 0.05,
      'env probes: a lit ceiling hardly lights surfaces facing down');
  finally FreeCubeImages(Faces) end;

  { a red +X face stays at +X after blurring }
  Faces := SolidFaces(8, [Red, Black, Black, Black, Black, Black]);
  try
    Blurred := BlurredFaces(Faces, 4, 32);
    try
      Check(Blurred[0].Colors[2, 2, 0].X > 0.8, 'env probes: blurred +X stays red');
      CheckNear(0, Blurred[0].Colors[2, 2, 0].Y, 'env probes: blurred +X has no green');
      Check(Blurred[1].Colors[2, 2, 0].X < 0.05, 'env probes: blurred -X stays dark');
      Check(Blurred[2].Colors[3, 2, 0].X > Blurred[2].Colors[0, 2, 0].X + 0.01,
        'env probes: +Y is redder towards +X');
    finally FreeCubeImages(Blurred) end;
  finally FreeCubeImages(Faces) end;
end;


procedure TestDamageEffects;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye: TVector3;
  RemoveMe: TRemoveType;
  Blob1, Blob2, M: TD3Monster;
  A: TD3Actor;
  Info: TD3DamageInfo;
  Health0, Debris0, I: Integer;
  MaxSpeed: Single;
  Hurt: TD3Trigger;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      RemoveMe := rtNone;
      Map.Update(0.05, RemoveMe);
      T := T + 0.05;
    end;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for damage effects');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    Blob1 := nil;
    Blob2 := nil;
    for M in Game.Monsters do
    begin
      M.Dormant := True;
      if M.Model.Entity.Name = 'blob_1' then
        Blob1 := M;
      if M.Model.Entity.Name = 'blob_2' then
        Blob2 := M;
    end;
    Check((Blob1 <> nil) and (Blob2 <> nil), 'blob_1 and blob_2 (the simple AI)');
    if (Blob1 = nil) or (Blob2 = nil) then
      Exit;
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    Step(0.2);

    { damage defs }
    Info := Game.DamageInfo('damage_test_gib');
    Check(Info.Found, 'damage_test_gib found');
    CheckEquals(200, Info.Damage, 'its damage');
    Check(Info.Gib, 'it gibs');
    CheckNear(60, Info.Knockback, 'its knockback');
    Info := Game.DamageInfo('damage_test_hurt');
    CheckEquals(5, Info.Damage, 'damage_test_hurt damage');
    Check(not Info.Gib, 'does not gib');
    CheckNear(20, Info.Knockback, 'knockback 20 when missing');
    Info := Game.DamageInfo('no_such_damage', 7);
    Check(not Info.Found, 'a missing def');
    CheckEquals(7, Info.Damage, 'keeps the default damage');

    { pain: a cry by the health left, the pain anim (the simple AI),
      pain_delay apart }
    Health0 := Blob1.Health;
    Game.DamageMonster(Blob1, 10, 'damage_test_hurt', D3ToCge(Vector3(1, 0, 0)));
    CheckEquals(Health0 - 10, Blob1.Health, 'blob_1 hurt by 10');
    CheckEquals('snd_pain_medium', Blob1.LastSound, 'a medium cry (health 70)');
    Check(Blob1.PainAnim, 'the pain anim plays');
    CheckEquals('pain', Blob1.Model.Instance.PlayingAnim, 'the blob''s "pain" anim');
    Blob1.LastSound := '';
    Game.DamageMonster(Blob1, 10, 'damage_test_hurt', D3ToCge(Vector3(1, 0, 0)));
    CheckEquals('', Blob1.LastSound, 'no second cry within pain_delay (0.3)');
    Step(0.5);
    Check(not Blob1.PainAnim, 'the pain anim is over');
    Check(Blob1.Model.Instance.PlayingAnim <> 'pain', 'back to the state''s anim (idle: notarget)');
    Game.DamageMonster(Blob1, 30, 'damage_test_hurt', D3ToCge(Vector3(1, 0, 0)));
    CheckEquals('snd_pain_large', Blob1.LastSound, 'a large cry (health 30)');

    { death without gibbing: snd_death, the ragdoll pushed along the hit }
    Game.DamageMonster(Blob1, 40, 'damage_test_bullet', D3ToCge(Vector3(0, 1, 0)));
    Check(Blob1.State = msDead, 'blob_1 dead (health -10, not past -20)');
    Check(not Blob1.Gibbed, 'not gibbed');
    CheckEquals('snd_death', Blob1.LastSound, 'its death sound');
    Check(Blob1.Ragdoll <> nil, 'a ragdoll');
    CheckEquals(1, Game.Kills, 'one kill');

    { gibbing: a gibbing def (or past -20): no ragdoll, gibs fly, the body
      shrivels away in a second }
    Debris0 := Game.Brass.Count;
    Game.DamageMonster(Blob2, 200, 'damage_test_gib', D3ToCge(Vector3(0, 1, 0)));
    Check(Blob2.State = msDead, 'blob_2 dead');
    Check(Blob2.Gibbed, 'gibbed');
    CheckEquals('snd_gibbed', Blob2.LastSound, 'snd_gibbed');
    Check(Blob2.Ragdoll = nil, 'no ragdoll for a gibbed body');
    CheckEquals(Debris0 + 3, Game.Brass.Count, 'its 3 def_dropGibItems fly as debris');
    { idAFEntity_Gibbable::SpawnGibs: (random direction +- the hit's) * 75,
      so one of them can come out slow: at least one flies }
    MaxSpeed := 0;
    for I := Debris0 to Game.Brass.Count - 1 do
      MaxSpeed := Max(MaxSpeed, Game.Brass[I].Velocity.Length);
    Check(MaxSpeed > 30, 'the gibs fly');
    Step(0.5);
    Check(Blob2.Model.Holder.Exists, 'the body is still there after 0.5 s');
    Check((Blob2.Model.Instance.SkinScale > 0.3) and (Blob2.Model.Instance.SkinScale < 0.7),
      Format('the body shrivelled half way (%.2f)', [Blob2.Model.Instance.SkinScale]));
    Step(0.6);
    Check(not Blob2.Model.Holder.Exists, 'the body is gone after a second');
    CheckEquals(2, Game.Kills, 'two kills');
    Step(4);
    CheckEquals(Debris0, Game.Brass.Count, 'the gibs are gone after their 4 s');

    { trigger_hurt: the player and monsters in it take its def's damage
      every "delay" }
    Hurt := nil;
    for I := 0 to Game.Triggers.Count - 1 do
      if Game.Triggers[I].Entity.Name = 'trigger_hurt_1' then
        Hurt := Game.Triggers[I];
    Check(Hurt <> nil, 'trigger_hurt_1');
    if Hurt = nil then
      Exit;
    Check(Hurt.Kind = tkHurt, 'a hurt trigger');
    CheckEquals('damage_test_hurt', Hurt.DamageDefName, 'its def_damage');
    CheckEquals(5, Hurt.Damage, 'its damage');
    Health0 := Game.Health;
    Eye := D3ToCge(Vector3(640, -260, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.1);
    CheckEquals(Health0 - 5, Game.Health, 'hurt by 5 on entering');
    CheckEquals('snd_pain_small', Game.LastPlayerSound, 'with the def''s effects (a cry)');
    Step(0.3);
    CheckEquals(Health0 - 5, Game.Health, 'not again before its delay (0.5)');
    Step(0.3);
    CheckEquals(Health0 - 10, Game.Health, 'hurt again after it');
    { a monster put in it }
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    M := nil;
    for I := 0 to Game.Monsters.Count - 1 do
      if (Game.Monsters[I].State <> msDead) and (Game.Monsters[I].Actor = nil) and
         not Game.Monsters[I].Model.Hidden then
        M := Game.Monsters[I];
    if M = nil then
      for I := 0 to Game.Monsters.Count - 1 do
        if (Game.Monsters[I].State <> msDead) and not Game.Monsters[I].Model.Hidden then
          M := Game.Monsters[I];
    Check(M <> nil, 'a live monster');
    if M <> nil then
    begin
      Health0 := M.Health;
      { moving in it: an AI touches triggers only when it moved
        (idAI::AnimMove) }
      for I := 1 to 12 do
      begin
        M.Model.Holder.Translation := D3ToCge(Vector3(640 + 4 * (I mod 2), -260, 0));
        Step(0.05);
      end;
      Check(M.Health < Health0, Format('%s is hurt in the trigger (%d of %d)', [M.Model.Entity.Name, M.Health, Health0]));
    end;

    { the player gibbed: no body, no ragdoll, gibs }
    Game.God := False;
    Debris0 := Game.Brass.Count;
    Game.DamagePlayer(300, 'damage_test_gib', D3ToCge(Vector3(1, 0, 0)));
    Check(Game.PlayerDead, 'the player died');
    Check(Game.PlayerGibbed, 'gibbed (damage_test_gib)');
    CheckEquals('snd_gibbed', Game.LastPlayerSound, 'snd_gibbed');
    CheckEquals(Debris0 + 2, Game.Brass.Count, 'its 2 def_dropGibItems');
    Step(0.3);
    Check(Game.PlayerRagdoll = nil, 'no ragdoll');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;


procedure TestExactStages;
var
  App: TAppearanceNode;
  M: TD3Material;
  Ctx: TD3ExprContext;
  Parms: TD3EntityParms;
  Keys: TStringList;
  DecalSys: TD3DecalSystem;
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye: TVector3;
  RemoveMe: TRemoveType;
  B: TD3BrushEntity;
  Root: TX3DRootNode;
  Kids: TMFNode;
  I, Shapes, Hidden, Before: Integer;
  D: TD3Decal;
  Census: TStringList;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      RemoveMe := rtNone;
      Map.Update(0.05, RemoveMe);
      T := T + 0.05;
    end;
  end;

  { shapes, and conditional ones (a Switch holding the shape) that are
    hidden (whichChoice -1) }
  procedure CountShapes(const Node: TX3DRootNode; out Shapes, Hidden: Integer);

    { the shapes of a group; a brush entity's clip model wraps them in a
      Collision node }
    procedure CountIn(const Children: TMFNode);
    var
      I: Integer;
    begin
      for I := 0 to Children.Count - 1 do
        if Children[I] is TShapeNode then
          Inc(Shapes)
        else
        if Children[I] is TSwitchNode then
        begin
          Inc(Shapes);
          if TSwitchNode(Children[I]).WhichChoice < 0 then
            Inc(Hidden);
        end else
        if Children[I] is TCollisionNode then
          CountIn(TCollisionNode(Children[I]).FdChildren);
    end;

  begin
    Shapes := 0;
    Hidden := 0;
    CountIn(Node.FdChildren);
  end;

begin
  { the parser: polygonOffset, decalInfo }
  M := Decls.Material('textures/test/decal_hole');
  CheckNear(1, M.PolygonOffset, 'polygonOffset without a value is 1');
  CheckNear(3, M.DecalStay, 'decalInfo stay');
  CheckNear(1, M.DecalFade, 'decalInfo fade');
  CheckVec3(Vector3(1, 1, 1), M.DecalStart.XYZ, 'decalInfo start color');
  CheckNear(0, M.DecalEnd.W, 'decalInfo end alpha');
  Check(M.Translucent, 'decal is translucent');
  M := Decls.Material('textures/test/floor');
  CheckNear(0, M.PolygonOffset, 'no polygonOffset by default');
  CheckNear(-1, M.DecalStay, 'no decalInfo by default');

  { deform turbulent: a table and three expressions, whitespace separated }
  M := Decls.Material('textures/test/pool');
  CheckEquals('turbulent', M.Deform, 'pool deform');
  CheckEquals('sintable', M.DeformTable, 'pool deform table');
  Check((M.DeformParms[0] <> nil) and (M.DeformParms[1] <> nil) and (M.DeformParms[2] <> nil),
    'turbulent: range, timeOfs and domain');
  Ctx := DefaultExprContext;
  Ctx.Time := 2;
  if M.DeformParms[2] <> nil then
  begin
    CheckNear(0.04, M.DeformParms[0].Eval(Ctx), 'turbulent range');
    CheckNear(0.4, M.DeformParms[1].Eval(Ctx), 'turbulent timeOfs (time * 0.2)');
    CheckNear(0.02, M.DeformParms[2].Eval(Ctx), 'turbulent domain');
  end;
  CheckEquals('textures/test/metal_d.tga', M.DiffuseImage, 'the pool is lit');

  { deform flare <size> }
  M := Decls.Material('textures/test/flare2');
  CheckEquals('flare', M.Deform, 'flare deform');
  Check(M.DeformParms[0] <> nil, 'flare size parsed');
  if M.DeformParms[0] <> nil then
    CheckNear(24, M.DeformParms[0].Eval(Ctx), 'flare size');

  { heat haze on a lit material: not glass, drawn as an overlay }
  M := Decls.Material('textures/test/hazewall');
  Check(not M.DrawAsGlass, 'hazewall has a diffuse stage: not glass');
  CheckEquals('textures/test/haze_local.tga', M.HazeNormalMap, 'hazewall heat haze normal map');
  CheckEquals('textures/test/metal_d.tga', M.DiffuseImage, 'hazewall diffuse');

  { stage "if" conditions and vertexColor }
  M := Decls.Material('textures/test/crateglow');
  CheckEquals(1, M.OverlayCount, 'crateglow: the glow is an overlay');
  Check(BaseStageCondition(M) = nil, 'crateglow base stage: no condition');
  Check(OverlayStageCondition(M, 0) <> nil, 'crateglow glow stage: an if condition');
  Check(M.StageVertexColor, 'crateglow glow stage: vertexColor');
  if OverlayStageCondition(M, 0) <> nil then
  begin
    Ctx := DefaultExprContext;
    Ctx.Parms[7] := 0;
    CheckNear(0, OverlayStageCondition(M, 0).Eval(Ctx), 'if ( parm7 > 0 ) with parm7 0');
    Ctx.Parms[7] := 1;
    CheckNear(1, OverlayStageCondition(M, 0).Eval(Ctx), 'if ( parm7 > 0 ) with parm7 1');
  end;
  M := Decls.ParseMaterial('test/inline_if',
    '{ if ( parm5 > 0.5 )' + LineEnding + 'blend add map a.tga }' + LineEnding +
    '{ blend add map b.tga inverseVertexColor }');
  try
    Check(BaseStageCondition(M) <> nil, 'plain material: the first stage''s if');
    CheckEquals(1, Length(M.ExtraStages), 'inline_if: an extra stage');
    if Length(M.ExtraStages) = 1 then
    begin
      Check(M.ExtraStages[0].Condition = nil, 'extra stage without an if');
      Check(M.ExtraStages[0].InverseVertexColor, 'extra stage inverseVertexColor');
    end;
  finally
    M.Free;
  end;
  M := Decls.ParseMaterial('test/inline_turb', 'deform turbulent testStrobeTable 0.1 time 5' + LineEnding +
    '{ blend add map a.tga }');
  try
    CheckEquals('teststrobetable', M.DeformTable, 'turbulent table (single tokens)');
    Check(M.DeformParms[2] <> nil, 'turbulent: three single token expressions');
    if M.DeformParms[2] <> nil then
      CheckNear(5, M.DeformParms[2].Eval(Ctx), 'turbulent domain 5');
  finally
    M.Free;
  end;

  { entity parms }
  Parms := TD3EntityParms.Create;
  Keys := TStringList.Create;
  try
    CheckNear(1, Parms.Parms[0], 'default parm0 (red) is 1');
    CheckNear(1, Parms.Parms[3], 'default parm3 (alpha) is 1');
    CheckNear(0, Parms.Parms[7], 'default parm7 is 0');
    Keys.Values['_color'] := '1 0.6 0.2';
    Keys.Values['shaderParm7'] := '1';
    Keys.Values['shaderParm11'] := '2.5';
    Parms.FromKeys(Keys);
    CheckNear(0.6, Parms.Parms[1], '_color green');
    CheckNear(0.2, Parms.Parms[2], '_color blue');
    CheckNear(1, Parms.Parms[7], 'shaderParm7');
    CheckNear(2.5, Parms.Parms[11], 'shaderParm11');
  finally
    Keys.Free;
    Parms.Free;
  end;

  { the decal system }
  DecalSys := TD3DecalSystem.Create(nil);
  try
    Check(DecalSys.Add('textures/test/decal_hole', Vector3(10, 20, 0), Vector3(0, 0, 1), 8, 0), 'decal added');
    CheckEquals(1, DecalSys.Decals.Count, 'one decal');
    D := DecalSys.Decals[0];
    CheckNear(3, D.Stay, 'decal stay from decalInfo');
    CheckNear(1, D.Fade, 'decal fade from decalInfo');
    CheckNear(1, D.Color(2).W, 'opaque while staying');
    CheckNear(0.5, D.Color(3.5).W, 'half faded');
    Check(not D.Expired(3.9), 'not expired while fading');
    Check(D.Expired(4.1), 'expired after stay + fade');
    DecalSys.Update(0);
    CheckNear(8, DecalSys.Scene.BoundingBox.Size.X, 'the quad is size wide');
    CheckNear(8, DecalSys.Scene.BoundingBox.Size.Z, 'the quad is size deep');
    CheckNear(0.5, DecalSys.Scene.BoundingBox.Center.Y, 'the quad is half a unit above the surface');
    DecalSys.Update(3.5);
    CheckEquals(1, DecalSys.Decals.Count, 'still there while fading');
    DecalSys.Update(4.1);
    CheckEquals(0, DecalSys.Decals.Count, 'removed when faded');
    Check(DecalSys.Scene.BoundingBox.IsEmpty, 'nothing drawn after the removal');
    for I := 0 to MaxDecals + 9 do
      DecalSys.Add('textures/test/decal_hole', Vector3(I, 0, 0), Vector3(0, 0, 1), 4, 10);
    CheckEquals(MaxDecals, DecalSys.Decals.Count, 'at most MaxDecals: the oldest go');
    CheckNear(10, DecalSys.Decals[0].Position.X, 'the oldest decals went');
    D := DecalSys.Decals[0];
    { a material without decalInfo: Doom 3's defaults }
    Check(DecalSys.Add('textures/test/metal', Vector3(0, 0, 0), Vector3(0, 0, 1), 4, 10), 'any material decals');
    D := DecalSys.Decals[DecalSys.Decals.Count - 1];
    CheckNear(10, D.Stay, 'default stay 10 s');
    CheckNear(4, D.Fade, 'default fade 4 s');
    CheckNear(0, D.Color(30).W, 'default end color: faded to nothing');
  finally
    DecalSys.Free;
  end;

  { in the map: conditional shapes, entity parms, projectile and FX decals }
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for exact stages');
    Check(ConditionalShapeCount >= 1, 'conditional shapes registered (crate_2 glow)');
    B := Map.FindBrush('crate_2');
    Check(B <> nil, 'crate_2 is a brush entity');
    if B <> nil then
    begin
      Check(B.Parms <> nil, 'crate_2 has parms');
      CheckNear(1, B.Parms.Parms[7], 'crate_2 shaderParm7 from the map');
      CheckNear(0.6, B.Parms.Parms[1], 'crate_2 _color green');
      Root := B.Scene.RootNode;
      UpdateAnimatedSurfaces(1);
      CountShapes(Root, Shapes, Hidden);
      CheckEquals(2, Shapes, 'crate_2: the lit box and its glow overlay');
      CheckEquals(0, Hidden, 'glow shown with parm7 1');
      { the conditional shape is the overlay: unlit, additive, blended (in
        the clip model's Collision node) }
      Kids := Root.FdChildren;
      for I := 0 to Root.FdChildren.Count - 1 do
        if Root.FdChildren[I] is TCollisionNode then
          Kids := TCollisionNode(Root.FdChildren[I]).FdChildren;
      for I := 0 to Kids.Count - 1 do
        if Kids[I] is TSwitchNode then
        begin
          Check(TSwitchNode(Kids[I]).FdChildren.Count = 1, 'the switch holds one shape');
          if TSwitchNode(Kids[I]).FdChildren[0] is TShapeNode then
          begin
            App := TShapeNode(TSwitchNode(Kids[I]).FdChildren[0]).Appearance;
            Check(App.Material is TUnlitMaterialNode, 'the conditional shape is the unlit overlay');
            Check(App.AlphaMode = amBlend, 'the overlay blends');
            Check((App.BlendMode <> nil) and (App.BlendMode.DestFactor = bdOne), 'the overlay adds');
          end;
        end;
      B.Parms.Parms[7] := 0;
      UpdateAnimatedSurfaces(1.1);
      CountShapes(Root, Shapes, Hidden);
      CheckEquals(1, Hidden, 'glow hidden with parm7 0 (setShaderParm)');
      B.Parms.Parms[7] := 1;
      UpdateAnimatedSurfaces(1.2);
      CountShapes(Root, Shapes, Hidden);
      CheckEquals(0, Hidden, 'glow back with parm7 1');
    end;
    B := Map.FindBrush('crate_1');
    if B <> nil then
    begin
      CountShapes(B.Scene.RootNode, Shapes, Hidden);
      CheckEquals(1, Shapes, 'crate_1 (metal): only the lit box');
    end;

    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.1);
    CheckEquals(0, Game.Decals.Decals.Count, 'no decals at the start');
    { a bullet east from room B's south: it hits the pillar at x = 480 }
    Before := Game.Projectiles.Count;
    Check(Game.SpawnProjectile('projectile_test_bullet', 'test', Eye + Vector3(60, 0, 0), Vector3(7200, 0, 0)) <> nil,
      'bullet spawned');
    Check(Game.Projectiles.Count = Before + 1, 'bullet launched');
    Step(0.3);
    CheckEquals(1, Game.Decals.Decals.Count, 'the bullet left a decal (mtr_detonate)');
    if Game.Decals.Decals.Count = 1 then
    begin
      D := Game.Decals.Decals[0];
      CheckEquals('textures/test/decal_hole', D.Material.Name, 'bullet decal material');
      CheckNear(8, D.Size, 'decal_size 8');
      { room B's south pillar (x 480..528, y -280..-232) is in the way }
      CheckNear(480, D.Position.X, 'on the pillar''s west face', 1);
      CheckNear(-1, D.Normal.X, 'the face''s normal');
      Check(Game.Decals.Scene.Parent = Map, 'the decal scene joined the map');
    end;
    { the FX's decal action: projected down onto the floor }
    Game.Activate(Game.FindEntity('fx_test_1'));
    Step(0.1);
    CheckEquals(2, Game.Decals.Decals.Count, 'the FX left a decal');
    if Game.Decals.Decals.Count = 2 then
    begin
      D := Game.Decals.Decals[1];
      CheckNear(32, D.Size, 'fx decal size');
      CheckNear(0, D.Position.Z, 'fx decal on the floor', 0.1);
      CheckNear(400, D.Position.X, 'fx decal under the fx', 0.1);
      CheckNear(1, D.Normal.Z, 'the floor''s normal');
    end;
    Step(4.5);
    CheckEquals(0, Game.Decals.Decals.Count, 'decals faded after 4 s');
    { idEntityFx::Event_ClearFx: neither "triggered" nor "restart", so the
      entity removed itself when its effect ended }
    Game.Activate(Game.FindEntity('fx_test_1'));
    Step(0.1);
    CheckEquals(0, Game.Decals.Decals.Count, 'fx_test_1 removed itself: no second play');
    Census := Game.EntityCensus;
    try
      Check(Census.IndexOf('fx_test_1'#9'func_fx'#9'removed'#9) >= 0, 'the census says fx_test_1 is removed');
    finally
      Census.Free;
    end;
    { idEntity::RemoveBinds: door_light_1 is bound to door_1, and goes with it }
    Game.RemoveEntity(Game.FindEntity('door_1'));
    { a removed monster's scripts end with it }
    for I := 0 to Game.Monsters.Count - 1 do
      if Game.Monsters[I].Model.Entity.Name = 'blob_scripted_1' then
      begin
        Check((Game.Monsters[I].Actor <> nil) and Game.Monsters[I].Actor.Thinking, 'blob_scripted_1 thinks');
        Game.RemoveEntity(Game.Monsters[I].Model.Entity);
        Check(Game.Monsters[I].Removed and not Game.Monsters[I].Actor.Thinking, 'removed, it no longer does');
      end;
    Census := Game.EntityCensus;
    try
      Check(Census.IndexOf('door_light_1'#9'func_static'#9'removed'#9) >= 0, 'an entity bound to a removed one goes too');
    finally
      Census.Free;
    end;
  finally
    Game.Free;
    World.Free;
  end;
end;


{ Roadmap item 3's leftovers: mirrors, deform tube / expand / move /
  eyeball, bumpy reflections, vertex colors, projected decals. }
procedure TestMirrorsDeformsDecals;
var
  M: TD3Material;
  Ctx: TD3ExprContext;
  Positions, Turned: array of TVector3;
  Indexes: array of Int32;
  UVs: array of TVector2;
  Islands: TD3EyeIslands;
  EyeIdx: TInt32List;
  SM: TD3StaticModel;
  S: TD3StaticSurface;
  Inverse: Boolean;
  Colors: TColorRGBANode;
  Root: TX3DRootNode;
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye: TVector3;
  RemoveMe: TRemoveType;
  I, Found, Before, NodesBefore: Integer;
  Shape: TShapeNode;
  Tex: TRenderedTextureNode;
  Geometry: TIndexedTriangleSetNode;
  D: TD3Decal;
  B: TD3BrushEntity;
  ME: TD3ModelEntity;
  EyesBefore: Integer;
  Coord: TCoordinateNode;

  { The I-th shape of a root (looking inside a Switch); nil for other nodes. }
  function ShapeAt(const Root: TX3DRootNode; const I: Integer): TShapeNode;
  var
    N: TX3DNode;
  begin
    Result := nil;
    N := Root.FdChildren[I];
    if N is TSwitchNode then
      if TSwitchNode(N).FdChildren.Count > 0 then
        N := TSwitchNode(N).FdChildren[0];
    if N is TShapeNode then
      Result := TShapeNode(N);
  end;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      RemoveMe := rtNone;
      Map.Update(0.05, RemoveMe);
      T := T + 0.05;
    end;
  end;

begin
  { the parser }
  M := Decls.Material('textures/test/mirror');
  Check(M.HasMirror, 'mirrorRenderMap stage parsed');
  CheckEquals(256, M.MirrorWidth, 'mirror width');
  CheckEquals(256, M.MirrorHeight, 'mirror height');
  Check(M.MirrorBlend = bmOpaque, 'the mirror stage is opaque');
  Check(M.DrawAsGlass, 'a material of only a mirror stage is drawn by GlassAppearance');
  M := Decls.Material('textures/test/beam');
  CheckEquals('tube', M.Deform, 'deform tube parsed');
  M := Decls.Material('textures/test/expand');
  CheckEquals('expand', M.Deform, 'deform expand parsed');
  Ctx := DefaultExprContext;
  Ctx.Time := 0;
  Check(M.DeformParms[0] <> nil, 'expand amount parsed');
  if M.DeformParms[0] <> nil then
  begin
    CheckNear(2, M.DeformParms[0].Eval(Ctx), 'expand amount at time 0 (2 + 2 * sin 0)');
    Ctx.Time := 0.5;
    CheckNear(4, M.DeformParms[0].Eval(Ctx), 'expand amount at time 0.5 (sinTable 0.25 = 1)');
  end;
  M := Decls.Material('textures/test/move');
  CheckEquals('move', M.Deform, 'deform move parsed');
  Ctx.Time := 1;
  if M.DeformParms[0] <> nil then
    CheckNear(16, M.DeformParms[0].Eval(Ctx), 'move amount at time 1');
  CheckEquals('eyeball', Decls.Material('textures/test/eyeball').Deform, 'deform eyeball parsed');
  CheckEquals('eyeball', Decls.Material('models/test/blob_eye').Deform, 'the blob eye material');
  Check(ReflectionKind(Decls.Material('textures/test/shinymetal')) = ssBumpyReflection,
    'a reflection stage of a material with a bump map is perturbed by it');
  Check(ReflectionKind(Decls.Material('textures/test/glass')) = ssReflection,
    'glass without a bump map reflects plainly');
  M := Decls.Material('textures/test/sign');
  Check(StageUsesVertexColors(M, -1, Inverse) and not Inverse, 'the sign''s stage uses vertex colors');
  M := Decls.Material('models/mapobjects/test/barrel');
  Check(M.DiffuseVertexColor, 'the barrel''s diffuse stage has vertexColor');
  Check(StageUsesVertexColors(M, -1, Inverse) and not Inverse, 'the barrel''s base stage uses vertex colors');
  Check(not StageUsesVertexColors(Decls.Material('textures/test/metal'), -1, Inverse), 'metal: no vertex colors');
  M := Decls.ParseMaterial('test/inline_inv', '{ blend diffusemap map a.tga inverseVertexColor }');
  try
    Check(M.DiffuseInverseVertexColor, 'inverseVertexColor on a diffuse stage');
    Check(StageUsesVertexColors(M, -1, Inverse) and Inverse, 'inverse vertex colors reported');
  finally
    M.Free;
  end;

  { deform tube: a vertical quad 16 wide (x) and 180 high (z) at y = 0 }
  SetLength(Positions, 4);
  Positions[0] := Vector3(0, 0, 0);
  Positions[1] := Vector3(16, 0, 0);
  Positions[2] := Vector3(16, 0, 180);
  Positions[3] := Vector3(0, 0, 180);
  Indexes := [0, 2, 1, 0, 3, 2];
  SetLength(Turned, 4);
  TubePositions(Positions, Indexes, Vector3(8, -100, 90), Turned);
  { seen from the front it keeps its plane (the short edges' points swap,
    as in Doom 3: tubes are two sided) }
  CheckVectorNear(Vector3(16, 0, 0), Turned[0], 'tube from the front: first point');
  CheckVectorNear(Vector3(0, 0, 0), Turned[1], 'tube from the front: second point');
  CheckVectorNear(Vector3(0, 0, 180), Turned[2], 'tube from the front: third point');
  CheckVectorNear(Vector3(16, 0, 180), Turned[3], 'tube from the front: fourth point');
  { seen from the side (+x) it turns to the y axis, still 16 wide }
  TubePositions(Positions, Indexes, Vector3(100, 0, 90), Turned);
  CheckVectorNear(Vector3(8, 8, 0), Turned[0], 'tube from the side: first point');
  CheckVectorNear(Vector3(8, -8, 0), Turned[1], 'tube from the side: second point');
  CheckVectorNear(Vector3(8, -8, 180), Turned[2], 'tube from the side: third point');
  CheckVectorNear(Vector3(8, 8, 180), Turned[3], 'tube from the side: fourth point');

  { deform eyeball: an eye quad at y = 0 facing -y, its origin triangle 4
    behind, its focus triangle 20 in front and 6 to the right }
  SetLength(Positions, 10);
  Positions[0] := Vector3(-16, 0, -16);
  Positions[1] := Vector3(16, 0, -16);
  Positions[2] := Vector3(16, 0, 16);
  Positions[3] := Vector3(-16, 0, 16);
  Positions[4] := Vector3(-2, 4, -2);
  Positions[5] := Vector3(2, 4, -2);
  Positions[6] := Vector3(0, 4, 2);
  Positions[7] := Vector3(4, -20, -2);
  Positions[8] := Vector3(8, -20, -2);
  Positions[9] := Vector3(6, -20, 2);
  Indexes := [0, 2, 1, 0, 3, 2, 4, 6, 5, 7, 9, 8];
  Check(EyeballIslands(Indexes, 10, Islands, 'test eye'), 'the eye surface has three islands');
  if Length(Islands) = 3 then
  begin
    CheckEquals(2, Length(Islands[0].Tris), 'the eye island: two triangles');
    CheckEquals(4, Length(Islands[0].Verts), 'the eye island: four vertexes');
    EyeIdx := EyeballIndexes(Islands, Indexes);
    try
      CheckEquals(6, EyeIdx.Count, 'only the eye triangles are drawn');
      Check((EyeIdx[0] = 0) and (EyeIdx[1] = 2) and (EyeIdx[2] = 1), 'the eye triangles keep their order');
    finally
      EyeIdx.Free;
    end;
    SetLength(UVs, 10);
    for I := 0 to 9 do
      UVs[I] := Vector2(7, 7);
    EyeballTexCoords(Islands, Positions, UVs);
    { one texture unit per world unit from the origin; the pupil (s, t =
      0.5) where the origin -> focus line crosses the eye: 1 unit right of
      its center }
    CheckNear(-15.99, UVs[0].X, 'eye corner (-16, -16) s', 0.1);
    CheckNear(-15.5, UVs[0].Y, 'eye corner (-16, -16) v (1 - t)', 0.1);
    CheckNear(15.05, UVs[2].X, 'eye corner (16, 16) s', 0.1);
    CheckNear(16.5, UVs[2].Y, 'eye corner (16, 16) v', 0.1);
    CheckNear(-0.47, (UVs[0].X + UVs[1].X + UVs[2].X + UVs[3].X) / 4, 'the pupil is 1 unit right of the eye center', 0.05);
    CheckNear(7, UVs[4].X, 'the origin triangle''s texture coordinates are left alone');
  end;
  Indexes := [0, 2, 1, 0, 3, 2];
  Check(not EyeballIslands(Indexes, 4, Islands, 'test eye'), 'one island is not an eye');

  { vertex colors of static models: the barrel's RGBA map, the sign's
    ASE color vertexes }
  SM := StaticModels.Model('models/mapobjects/test/barrel.lwo');
  Check(SM <> nil, 'barrel loads');
  if SM <> nil then
  begin
    S := FindSurface(SM, 'models/mapobjects/test/barrel');
    Check((S <> nil) and S.HasColors, 'the barrel sides have vertex colors');
    if (S <> nil) and S.HasColors then
    begin
      { the side quads are written top ring first (reversed, clockwise) }
      CheckNear(1, S.Colors[0].X, 'top ring color (LWO RGBA map)');
      CheckNear(0.4, S.Colors[2].X, 'bottom ring color');
      CheckNear(1, S.Colors[0].W, 'RGBA alpha');
    end;
  end;
  SM := StaticModels.Model('models/mapobjects/test/sign.ase');
  Check(SM <> nil, 'sign.ase loads');
  if SM <> nil then
  begin
    S := FindSurface(SM, 'textures/test/sign');
    Check(S <> nil, 'the sign''s surface');
    if S <> nil then
    begin
      CheckEquals(2, S.TriangleCount, 'the sign is a quad');
      Check(S.HasColors, 'ASE color vertexes loaded');
      if S.HasColors then
      begin
        CheckVec3(Vector3(1, 0, 0), S.Colors[0].XYZ, 'bottom corner red (MESH_CFACELIST)');
        CheckVec3(Vector3(0, 1, 0), S.Colors[2].XYZ, 'top corner green');
      end;
    end;
    Root := SM.BuildNode;
    try
      Found := 0;
      for I := 0 to Root.FdChildren.Count - 1 do
      begin
        Shape := ShapeAt(Root, I);
        if (Shape <> nil) and (Shape.Geometry is TIndexedTriangleSetNode) and
           (TIndexedTriangleSetNode(Shape.Geometry).Color is TColorRGBANode) then
        begin
          Inc(Found);
          CheckEquals(6, TColorRGBANode(TIndexedTriangleSetNode(Shape.Geometry).Color).FdColor.Count,
            'a color per vertex on the sign''s shape');
          Check(TColorRGBANode(TIndexedTriangleSetNode(Shape.Geometry).Color).Mode = cmModulate,
            'vertex colors modulate the stage');
        end;
      end;
      CheckEquals(1, Found, 'the sign''s vertexColor stage got the colors');
    finally
      Root.Free;
    end;
  end;
  Colors := VertexColorNode([Vector4(1, 0, 0, 1)], True);
  try
    CheckNear(0, Colors.FdColor.Items[0].X, 'inverseVertexColor: 1 - red');
    CheckNear(1, Colors.FdColor.Items[0].Y, 'inverseVertexColor: 1 - green');
    CheckNear(0, Colors.FdColor.Items[0].W, 'inverseVertexColor: 1 - alpha');
  finally
    Colors.Free;
  end;

  { in the map }
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    EyesBefore := EyeballSurfaceCount;
    Check(Map.LoadMap('testmap'), 'load testmap for mirrors and deforms');
    CheckEquals(1, TubeSurfaceCount, 'the beam is the one tube surface');
    Check(EyeballSurfaceCount - EyesBefore >= 2, 'the wall eye and the blobs'' eyes are eyeball surfaces');
    { the mirror: a RenderedTexture with a ViewpointMirror on the mirror
      quad, with MIRROR-PLANE texture coordinates }
    Found := 0;
    if Map.AreaNonSolidScene(0) <> nil then
      for I := 0 to Map.AreaNonSolidScene(0).RootNode.FdChildren.Count - 1 do
      begin
        Shape := ShapeAt(Map.AreaNonSolidScene(0).RootNode, I);
        if (Shape = nil) or not (Shape.Appearance.Material is TUnlitMaterialNode) then
          Continue;
        if TUnlitMaterialNode(Shape.Appearance.Material).EmissiveTexture is TRenderedTextureNode then
        begin
          Inc(Found);
          Tex := TRenderedTextureNode(TUnlitMaterialNode(Shape.Appearance.Material).EmissiveTexture);
          Check(Tex.Viewpoint is TViewpointMirrorNode, 'the mirror texture renders from the mirrored camera');
          Check(Tex.Update = upAlways, 'the mirror renders every frame');
          CheckEquals(256, Tex.FdDimensions.Items[0], 'mirrorRenderMap width');
          Check((Shape.Geometry is TIndexedTriangleSetNode) and
            (TIndexedTriangleSetNode(Shape.Geometry).TexCoord is TTextureCoordinateGeneratorNode) and
            (TTextureCoordinateGeneratorNode(TIndexedTriangleSetNode(Shape.Geometry).TexCoord).Mode = 'MIRROR-PLANE'),
            'mirror plane texture coordinates');
        end;
      end;
    CheckEquals(1, Found, 'room A has one mirror');
    { the wall eye: a shape of 6 indexes over 10 vertexes, texture
      coordinates projected }
    Found := 0;
    if Map.AreaNonSolidScene(0) <> nil then
      for I := 0 to Map.AreaNonSolidScene(0).RootNode.FdChildren.Count - 1 do
      begin
        Shape := ShapeAt(Map.AreaNonSolidScene(0).RootNode, I);
        if (Shape <> nil) and (Shape.Geometry is TIndexedTriangleSetNode) then
        begin
          Geometry := TIndexedTriangleSetNode(Shape.Geometry);
          if (Geometry.FdIndex.Count = 6) and (Geometry.Coord is TCoordinateNode) and
             (TCoordinateNode(Geometry.Coord).FdPoint.Count = 10) then
          begin
            Inc(Found);
            Check(Geometry.TexCoord is TTextureCoordinateNode, 'eye texture coordinates');
            if Geometry.TexCoord is TTextureCoordinateNode then
              Check(Abs(TTextureCoordinateNode(Geometry.TexCoord).FdPoint.Items[0].X) > 5,
                'the eye''s texture coordinates are projected (one unit per world unit)');
          end;
        end;
      end;
    CheckEquals(1, Found, 'the wall eye draws its eye triangles only');
    { the bumpy reflection: an effect with the EyeWorldSpace library }
    Found := 0;
    if Map.AreaScene(0) <> nil then
      for I := 0 to Map.AreaScene(0).RootNode.FdChildren.Count - 1 do
      begin
        Shape := ShapeAt(Map.AreaScene(0).RootNode, I);
        if (Shape <> nil) and (Shape.Appearance.FdEffects.Count > 0) and
           (Shape.Appearance.FdEffects[0] is TEffectNode) and
           (TEffectNode(Shape.Appearance.FdEffects[0]).FdShaderLibraries.Count = 1) then
        begin
          Inc(Found);
          Check(Shape.Appearance.Material is TMaterialNode, 'the bumpy reflection is a lit material (for the bump map)');
          Check(Shape.Shading = shPhong, 'the bumpy reflection needs Phong shading');
        end;
      end;
    Check(Found >= 1, 'the shiny pillar''s reflection is bumpy');
    { the tube turns to the view: from room B's west the beam (x 552..568
      at y = 100) faces +x }
    UpdateViewDeforms(D3ToCge(Vector3(400, 100, 68)));
    Found := 0;
    if Map.AreaNonSolidScene(1) <> nil then
      for I := 0 to Map.AreaNonSolidScene(1).RootNode.FdChildren.Count - 1 do
      begin
        Shape := ShapeAt(Map.AreaNonSolidScene(1).RootNode, I);
        if (Shape <> nil) and (Shape.Geometry is TIndexedTriangleSetNode) and
           (TIndexedTriangleSetNode(Shape.Geometry).Coord is TCoordinateNode) then
        begin
          Coord := TCoordinateNode(TIndexedTriangleSetNode(Shape.Geometry).Coord);
          if (Coord.FdPoint.Count = 4) and (Abs(Coord.FdPoint.Items[0].X - 560) < 0.01) and
             (Abs(Coord.FdPoint.Items[0].Z + 100) < 8.01) then
          begin
            Inc(Found);
            CheckNear(8, Abs(Coord.FdPoint.Items[0].Z + 100), 'the beam turned across the view, 16 wide');
            CheckNear(8, Abs(Coord.FdPoint.Items[2].Z + 100), 'the beam''s far end too');
          end;
        end;
      end;
    CheckEquals(1, Found, 'the beam faces the camera');
    { the blob's eye follows its head: its texture coordinates are
      projected from the skinned positions }
    ME := Map.FindModelEntity('blob_1');
    Check(ME <> nil, 'blob_1 has a model');
    { a wound (idRenderModelOverlay) on its +x side: a shape sharing the
      mesh's coordinates, so it moves with the animation; 6 at most }
    if ME <> nil then
    begin
      CheckEquals(0, ME.Instance.OverlayCount, 'no overlays yet');
      Check(ME.Instance.AddOverlay('textures/test/decal_hole',
        ME.Instance.Scene.WorldToLocal(ME.Holder.Translation + Vector3(0, 45, 0)), D3ToCge(Vector3(1, 0, 0)), 20) > 0,
        'a wound overlay covers some triangles');
      CheckEquals(1, ME.Instance.OverlayCount, 'one overlay');
      for I := 1 to 8 do
        ME.Instance.AddOverlay('textures/test/decal_hole',
          ME.Instance.Scene.WorldToLocal(ME.Holder.Translation + Vector3(0, 45, 0)), D3ToCge(Vector3(1, 0, 0)), 20);
      Check(ME.Instance.OverlayCount <= 6, 'the oldest overlays go (6 at most)');
      ME.Instance.ClearOverlays;
      CheckEquals(0, ME.Instance.OverlayCount, 'overlays cleared');
    end;
    if ME <> nil then
    begin
      Found := 0;
      for I := 0 to ME.Instance.Scene.RootNode.FdChildren.Count - 1 do
      begin
        Shape := ShapeAt(ME.Instance.Scene.RootNode, I);
        if (Shape <> nil) and (Shape.Geometry is TIndexedTriangleSetNode) and
           (TIndexedTriangleSetNode(Shape.Geometry).FdIndex.Count = 6) then
        begin
          Inc(Found);
          Geometry := TIndexedTriangleSetNode(Shape.Geometry);
          if Geometry.TexCoord is TTextureCoordinateNode then
          begin
            CheckNear(-6.43, TTextureCoordinateNode(Geometry.TexCoord).FdPoint.Items[0].X,
              'the blob eye''s s from the origin through the focus', 0.1);
            CheckNear(-5.5, TTextureCoordinateNode(Geometry.TexCoord).FdPoint.Items[0].Y,
              'the blob eye''s v', 0.1);
          end else
            Check(False, 'the blob eye has texture coordinates');
        end;
      end;
      CheckEquals(1, Found, 'the blob draws its eye quad');
    end;

    { projected decals: onto crate_1's top (an entity scene) and across
      the south wall and the floor (the world) }
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.1);
    B := Map.FindBrush('crate_1');
    Check(B <> nil, 'crate_1');
    Before := 0;
    NodesBefore := 0;
    if B <> nil then
    begin
      Before := B.Scene.Count;
      NodesBefore := B.Scene.RootNode.FdChildren.Count;
    end;
    Game.AddDecal('textures/test/decal_hole', Vector3(128, -160, 64), Vector3(0, 0, 1), 8);
    CheckEquals(1, Game.Decals.Decals.Count, 'a decal on the crate');
    if Game.Decals.Decals.Count = 1 then
    begin
      D := Game.Decals.Decals[0];
      Check(D.Target > 0, 'the decal is on an entity scene');
      { the box across the top face's two triangles (its diagonal splits
        it): two to six triangles, nothing from the sides }
      Check((D.TriangleCount >= 2) and (D.TriangleCount <= 6),
        Format('the crate''s top face, clipped (%d triangles)', [D.TriangleCount]));
      CheckEquals(1, Game.Decals.TargetCount, 'one entity scene holds decals');
      if Length(D.Vertexes) >= 3 then
      begin
        CheckNear(32, D.Vertexes[0].Position.Y, 'the decal is in the crate''s local coordinates (its top at 32)');
        CheckNear(1, D.Vertexes[0].Fade, 'on the surface: no depth fade');
        Check((D.Vertexes[0].TexCoord.X >= -0.01) and (D.Vertexes[0].TexCoord.X <= 1.01), 'texture coordinates across the box');
      end;
    end;
    Step(0.1);
    if B <> nil then
    begin
      CheckEquals(Before + 1, B.Scene.Count, 'the crate''s scene got a child scene of decal shapes');
      { its own nodes untouched: a change there is a ChangedAll of the crate }
      CheckEquals(NodesBefore, B.Scene.RootNode.FdChildren.Count, 'the crate''s own nodes are unchanged');
    end;
    Game.AddDecal('textures/test/decal_hole', Vector3(-200, -256, 4), Vector3(0, 1, 0), 16);
    CheckEquals(2, Game.Decals.Decals.Count, 'a decal on the south wall near the floor');
    if Game.Decals.Decals.Count = 2 then
    begin
      D := Game.Decals.Decals[1];
      CheckEquals(0, D.Target, 'the wall decal is on the world');
      Check(D.TriangleCount > 2, Format('the wall and the floor both got pieces (%d triangles)', [D.TriangleCount]));
      Found := 0;
      for I := 0 to High(D.Vertexes) do
        if D.Vertexes[I].Fade < 0.99 then
          Inc(Found);
      Check(Found > 0, 'the floor piece fades with the depth');
    end;
    Step(0.1);
    Check(not Game.Decals.Scene.BoundingBox.IsEmpty, 'the world decal is drawn');
    Step(4.5);
    CheckEquals(0, Game.Decals.Decals.Count, 'the decals faded');
    CheckEquals(0, Game.Decals.TargetCount, 'the crate''s decals went with them');
  finally
    Game.Free;
    World.Free;
  end;
end;

procedure TestGuiScripts;
var
  Gui: TD3Gui;
  W, Btn, Body, Hidden: TD3GuiWindow;
  V: TVector4;
  Img: TRGBAlphaImage;
  C: TVector4;
  F: TD3Font;
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye: TVector3;
  RemoveMe: TRemoveType;
  S, Panel, Status: TD3GuiSurface;
  L, Renders: Integer;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      RemoveMe := rtNone;
      Map.Update(0.05, RemoveMe);
      T := T + 0.05;
    end;
  end;

begin
  Gui := TD3Gui.Create;
  try
    Check(Gui.LoadFromVfs('guis/test_panel.gui'), 'load test_panel.gui for scripts');
    Check(Gui.Interactive, 'the panel has onAction windows: interactive');
    Btn := Gui.FindWindow('button');
    Body := Gui.FindWindow('body');
    Hidden := Gui.FindWindow('hidden');
    W := Gui.FindWindow('blink');
    Check((Btn <> nil) and (Body <> nil) and (Hidden <> nil) and (W <> nil), 'panel windows found');
    if (Btn = nil) or (Body = nil) or (Hidden = nil) or (W = nil) then
      Exit;
    Check(Btn.OnAction <> nil, 'button onAction parsed');
    if Btn.OnAction <> nil then
    begin
      CheckEquals(4, Btn.OnAction.Count, 'button onAction: 4 commands');
      CheckEquals('set', Btn.OnAction[0].Name, 'first command');
      CheckEquals('transition', Btn.OnAction[2].Name, 'third command');
      CheckEquals(4, Length(Btn.OnAction[2].Args), 'transition arguments');
    end;
    Check((Btn.OnMouseEnter <> nil) and (Btn.OnMouseExit <> nil), 'mouse enter / exit scripts');
    CheckEquals(3, Length(W.TimeEvents), 'blink: 3 onTime events');
    if Length(W.TimeEvents) = 3 then
    begin
      CheckEquals(500, W.TimeEvents[1].Time, 'onTime 500');
      CheckEquals('resettime', W.TimeEvents[2].Script[0].Name, 'resetTime at 1000');
    end;
    Check(Gui.FindWindow('bg').NoEvents, 'bg noevents');
    CheckEquals('fonts/test', Gui.Desktop.Font, 'desktop font');
    CheckEquals('fonts/test', Btn.FontName, 'children inherit the font');
    CheckEquals('$buttoncolor', Btn.Exprs.Values['backcolor'], 'backcolor is a variable reference');
    V := Gui.PropVec4(Btn, 'backcolor');
    CheckNear(0.3, V.Y, 'backcolor from the buttoncolor variable (definevec4)');
    CheckEquals(1, Length(Gui.Desktop.TimeEvents), 'desktop onTime 0');

    { time lines and transitions }
    Gui.SetState('gui_parm1', 'X');
    Gui.Activate(0);
    Gui.Update(0);
    Check(Gui.PropVisible(W), 'blink visible at 0 ms');
    CheckEquals(1, Gui.TransitionCount, 'the body forecolor transition started at 0 ms');
    V := Gui.PropVec4(Body, 'forecolor');
    CheckNear(0, V.X, 'transition start: black');
    Gui.Update(250);
    V := Gui.PropVec4(Body, 'forecolor');
    CheckNear(0.3, V.X, 'transition half way (linear)', 0.03);
    Gui.Update(600);
    Check(not Gui.PropVisible(W), 'blink hidden after 500 ms');
    CheckEquals(0, Gui.TransitionCount, 'transition done after 500 ms');
    V := Gui.PropVec4(Body, 'forecolor');
    CheckNear(0.6, V.X, 'transition end value kept');
    { resetTime at 1000 ms: the onTime 0 fires on the next update }
    Gui.Update(1100);
    Gui.Update(1150);
    Check(Gui.PropVisible(W), 'blink visible again after resetTime');
    Gui.Update(1600);
    Check(not Gui.PropVisible(W), 'blink keeps blinking');
    Check(Gui.Dirty, 'changes mark the GUI dirty');

    { the cursor: mouse enter / exit }
    Gui.SetCursor(320, 430);
    Check(Gui.CursorShown, 'cursor shown');
    V := Gui.PropVec4(Btn, 'backcolor');
    CheckNear(0.5, V.Y, 'onMouseEnter color');
    Gui.SetCursor(320, 200);
    V := Gui.PropVec4(Btn, 'backcolor');
    CheckNear(0.3, V.Y, 'onMouseExit restores the variable color');

    { clicks }
    Gui.SetCursor(320, 430);
    Check(Gui.Click, 'click on the button runs its onAction');
    CheckEquals('activate ; runScript test_gui_clicked', Gui.TakeCmd, 'commands for the entity');
    CheckEquals('CLICKED', Gui.StateValue('gui_clicked'), 'set "gui::gui_clicked"');
    CheckEquals('CLICKED', Gui.PropText(Gui.FindWindow('status')), 'the status text shows the state');
    CheckEquals(1, Gui.TransitionCount, 'the header transition started');
    CheckEquals('', Gui.TakeCmd, 'commands taken once');
    Gui.SetCursor(320, 200);
    Check(Gui.Click, 'a click over noevents windows reaches the desktop');
    CheckEquals('activate', Gui.TakeCmd, 'the desktop onAction');
    Gui.ClearCursor;
    Check(not Gui.Click, 'no click without the cursor');

    { expressions }
    CheckNear(1, Gui.Eval(nil, '1 + 2 * 3 == 7'), 'arithmetic and comparison');
    CheckNear(0, Gui.Eval(nil, '(1 + 2) * 3 == 7'), 'parentheses');
    Gui.SetState('x', '2');
    CheckNear(1, Gui.Eval(nil, 'gui::x > 1 && gui::x < 3'), 'gui:: variables and &&');
    CheckNear(0, Gui.Eval(nil, '!gui::x'), 'not');
    CheckNear(0.1, Gui.Eval(Btn, '$buttoncolor'), 'a vec4 variable gives its first component');
    CheckNear(0, Gui.Eval(nil, 'button::visible == 0 || gui::x == 3'), 'window properties and ||');
    Hidden.SetProp('visible', 'gui::x == 2');
    Check(Gui.PropVisible(Hidden), 'visible expression true');
    Gui.SetState('x', '5');
    Check(not Gui.PropVisible(Hidden), 'visible expression false');
    Hidden.SetProp('visible', '0');
    CheckEquals('', Hidden.Exprs.Values['visible'], 'a constant replaces the expression');

    { rendering: the cursor and the Doom 3 font }
    Gui.SetCursor(100, 100);
    Img := RenderGui(Gui, nil);
    try
      Check(not Gui.Dirty, 'rendered: clean');
      C := PixelAt(Img, 104, 113);
      Check(C.X > 0.9, Format('cursor arrow drawn (white), got %s', [C.ToString]));
      Check(BrightPixels(Img, 200, 10, 440, 100) > 50, 'header text drawn with the Doom 3 font');
      C := PixelAt(Img, 10, 5);
      Check((C.X > 0.9) and (C.Y > 0.9), Format('header flashes yellow (the click''s transition), got %s', [C.ToString]));
    finally
      Img.Free;
    end;
    Gui.ClearCursor;
    Gui.Update(1700);
    Gui.FindWindow('status').SetProp('visible', '1');
    Img := RenderGui(Gui, nil);
    try
      { the glyphs are filtered (anti-aliased): thin strokes aren't all white }
      Check(LitPixels(Img, 30, 440, 190, 470) > 100, Format('the status text (CLICKED) drawn at textscale 0.3 (12 pt font): %d lit pixels',
        [LitPixels(Img, 30, 440, 190, 470)]));
    finally
      Img.Free;
    end;
  finally
    Gui.Free;
  end;

  F := D3Font('fonts/test');
  Check(F <> nil, 'fonts/test loaded (fonts/english/test/fontImage_NN.dat)');
  if F <> nil then
  begin
    Check((F.Sizes[0] <> nil) and (F.Sizes[1] <> nil) and (F.Sizes[2] <> nil), 'three font sizes');
    CheckEquals(12, F.Sizes[0].PointSize, 'small font 12 pt');
    Check(F.SizeFor(0.25) = F.Sizes[0], 'textscale 0.25: the 12 pt font');
    Check(F.SizeFor(0.5) = F.Sizes[1], 'textscale 0.5: the 24 pt font');
    Check(F.SizeFor(1) = F.Sizes[2], 'textscale 1: the 48 pt font');
    CheckNear(1, F.Sizes[2].GlyphScale, 'glyphScale of 48 pt');
    CheckNear(4, F.Sizes[0].GlyphScale, 'glyphScale of 12 pt (48 / 12)');
    Check(F.Sizes[2].Glyphs[Ord('A')].Page <> nil, 'glyph page loaded');
    Check(F.Sizes[2].Glyphs[Ord('A')].XSkip > 20, 'glyph advance');
    Check(F.TextWidth('AREA', 1) > 80, 'text width at textscale 1');
    CheckNear(F.TextWidth('AREA', 1) * 0.5, F.TextWidth('AREA', 0.5), 'text width scales', 4);
    Check(F.LineHeight(1) > 40, 'line height');
  end;
  Check(D3Font('fonts/missing') = nil, 'a missing font: nil (CGE font fallback)');
  Check(D3Font('fonts/test') = F, 'fonts are cached');

  { in the map: live GUI surfaces, the player's focus, clicks }
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for GUIs');
    CheckEquals(2, Map.GuiSurfaces.Count, 'two live GUIs: the panel and the status screen');
    Panel := nil;
    Status := nil;
    for S in Map.GuiSurfaces do
      if SameText(S.EntityName, 'panel_1') then
        Panel := S
      else
        Status := S;
    Check(Panel <> nil, 'the panel GUI surface');
    Check(Status <> nil, 'the status screen GUI surface');
    if (Panel = nil) or (Status = nil) then
      Exit;
    Check(Panel.Gui.Interactive, 'the panel is interactive');
    Check(not Status.Gui.Interactive, 'the status screen has no events');
    CheckEquals('AREA A', Panel.Gui.StateValue('gui_parm1'), 'the entity keys are the state');
    CheckEquals(1, Panel.Nodes.Count, 'one texture node shows the panel');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Eye := D3ToCge(Vector3(-190, -60, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.PlayerViewDir := D3ToCge(Vector3(-1, 0, 0.21)).Normalize;
    Step(0.2);
    Check(Panel.Renders >= 1, 'the panel was redrawn (its transition)');
    Check(Panel.Url <> '', 'the panel has its own texture URL');
    Check(Game.GuiFocus = Panel, 'looking at the panel from 60 units: focus');
    if Game.GuiFocus = Panel then
    begin
      CheckNear(320, Panel.Gui.CursorX, 'cursor x at the panel center', 20);
      CheckNear(430, Panel.Gui.CursorY, 'cursor y on the button', 30);
    end;
    L := Map.FindLight('light_panel_1');
    Check(L >= 0, 'light_panel_1 exists');
    if L >= 0 then
      Check(not Map.Light(L).StartOn, 'the panel light starts off');
    { the weapon rises for a second after the spawn, then lowers for the
      focused GUI }
    Step(1.2);
    Renders := Panel.Renders;
    Game.AttackOnce;
    Step(0.3);
    CheckEquals(1, Game.GuiClicks, 'the attack button clicked the GUI');
    CheckEquals('CLICKED', Panel.Gui.StateValue('gui_clicked'), 'the button''s onAction ran');
    if L >= 0 then
      Check(Map.Light(L).StartOn, 'the GUI''s activate command switched the panel''s light on');
    Check(Panel.Renders > Renders, 'redrawn after the click');
    Check((Game.Weapon <> nil) and (Game.Weapon.Status in [wsLowering, wsHolstered]), 'the weapon lowers while a GUI has the focus');
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));
    Step(0.1);
    Check(Game.GuiFocus = nil, 'looking away: no focus');
    Check(not Panel.Gui.CursorShown, 'the cursor is gone');
    Check(Map.SetGuiParm(Game.FindEntity('panel_1'), 'gui_parm1', 'HELLO') >= 1, 'setGuiParm reaches the live GUI');
    CheckEquals('HELLO', Panel.Gui.StateValue('gui_parm1'), 'the state changed');
    Check(Panel.Gui.Dirty, 'the state change redraws it');
    { the status screen in room B is out of sight: it doesn't run }
    Check(Status.Renders <= 1, 'a GUI out of sight is not redrawn');
  finally
    Game.Free;
    World.Free;
  end;
end;


procedure TestPlayerInfo;
var
  Pda: TD3PdaDecl;
  Email: TD3EmailDecl;
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye: TVector3;
  RemoveMe: TRemoveType;
  B: TD3BrushEntity;
  L, Armor, Health: Integer;
  Mon: TD3Monster;
  P: TD3Projectile;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      RemoveMe := rtNone;
      Map.Update(0.05, RemoveMe);
      T := T + 0.05;
    end;
  end;

  procedure Activate(const AName: String);
  begin
    Check(Game.FindEntity(AName) <> nil, 'entity ' + AName + ' exists');
    if Game.FindEntity(AName) <> nil then
      Game.Activate(Game.FindEntity(AName));
  end;

  function PanelGuiName: String;
  var
    S: TD3GuiSurface;
  begin
    Result := '';
    for S in Map.GuiSurfaces do
      if S.EntityName = 'panel_1' then
        Exit(S.Gui.Name);
  end;

begin
  { the PDA decls }
  CheckEquals(2, Decls.DeclCount(dtPda), 'pda decls (pdas/test.pda)');
  CheckEquals(4, Decls.DeclCount(dtEmail), 'email decls');
  CheckEquals(1, Decls.DeclCount(dtAudio), 'audio decls');
  CheckEquals(1, Decls.DeclCount(dtVideo), 'video decls');
  Pda := PdaDecl('pda_test_admin');
  Check(Pda <> nil, 'pda_test_admin parsed');
  if Pda <> nil then
  begin
    CheckEquals('A. Administrator', Pda.FullName, 'pda fullname');
    CheckEquals('Facilities', Pda.Post, 'pda post');
    CheckEquals('Admin', Pda.Security, 'pda security');
    CheckEquals(2, Pda.Emails.Count, 'pda emails');
    CheckEquals('test_email_pump', Pda.Emails[0], 'pda first email');
    CheckEquals(1, Pda.Audios.Count, 'pda audio logs');
    CheckEquals(1, Pda.Videos.Count, 'pda videos');
  end;
  Check(PdaDecl('PDA_TEST_ADMIN') = Pda, 'pda decls are cached, case-insensitive');
  Email := EmailDecl('test_email_welcome');
  Check(Email <> nil, 'email parsed');
  if Email <> nil then
  begin
    CheckEquals('Welcome', Email.Subject, 'email subject');
    CheckEquals('Castle Doom 3', Email.From, 'email from');
    Check(Pos('Press Tab', Email.Text) > 0, 'email text lines joined');
    Check(Pos(#10, Email.Text) > 0, 'email text newline');
  end;
  Check(AudioDecl('test_audio_log') <> nil, 'audio parsed');
  if AudioDecl('test_audio_log') <> nil then
    CheckEquals('test_hum', AudioDecl('test_audio_log').Audio, 'audio shader');
  Check((VideoDecl('test_video_intro') <> nil) and (VideoDecl('test_video_intro').VideoName = 'Intro'), 'video parsed');
  if VideoDecl('test_video_intro') <> nil then
    CheckEquals('video/test.roq', Decls.Material(VideoDecl('test_video_intro').Video).VideoMap,
      'the video decl''s material plays video/test.roq');
  Check(PdaDecl('missing') = nil, 'missing pda');

  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for player info');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.1);
    { the personal PDA from the start }
    CheckEquals(1, Game.Pdas.Count, 'the personal PDA at the start');
    CheckEquals('personal', Game.Pdas[0], 'personal PDA');

    { tips }
    Activate('target_tip_1');
    CheckEquals('TIP', Game.TipTitle, 'tip title');
    CheckEquals('Press E to use panels and doors', Game.TipText, 'tip text');
    Step(1);
    Eye := D3ToCge(Vector3(-160, 0, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.1);
    CheckEquals('Press E to use panels and doors', Game.TipText, 'the tip stays in the first 2 s');
    Step(1.1);
    CheckEquals('', Game.TipText, 'the tip hides once the player walked 96 units after 2 s');

    { objectives }
    Activate('target_primaryobjective_1');
    CheckEquals('Reach room B', Game.MissionObjective, 'the mission objective');
    Activate('item_objective_1');
    CheckEquals(1, Game.ObjectiveCount, 'an objective given');
    CheckEquals('Find the keycard', Game.Objective(0).Title, 'objective title');
    Check(not Game.Objective(0).Complete, 'not complete yet');
    CheckEquals('New Objective', Game.ObjectiveNotice, 'the new objective notice');
    Activate('item_objective_1');
    CheckEquals(1, Game.ObjectiveCount, 'an objective is given once');
    Activate('item_objectivecomplete_1');
    Check(Game.Objective(0).Complete, 'objective completed');
    CheckEquals('Objective Complete', Game.ObjectiveNotice, 'the completion notice');
    CheckEquals('The locker is open.', Game.ObjectiveNoticeText, 'the completion text');
    Step(2.1);
    Eye := D3ToCge(Vector3(-160, 100, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.1);
    CheckEquals('', Game.ObjectiveNotice, 'the notice hides once the player walked 64 units');

    { radio chatter: 2 s, then its target (light_trig) }
    L := Map.FindLight('light_trig');
    Check((L >= 0) and not Map.Light(L).StartOn, 'light_trig off before the chatter');
    Activate('func_radiochatter_1');
    Check(Game.RadioChatter, 'radio chatter on');
    Step(1);
    Check(Game.RadioChatter, 'radio chatter still on after 1 s');
    Step(1.2);
    Check(not Game.RadioChatter, 'radio chatter over after 2 s');
    if L >= 0 then
      Check(Map.Light(L).StartOn, 'the chatter activated its target when it ended');

    { shader parms and fades of brush entities }
    B := Map.FindBrush('crate_2');
    Check((B <> nil) and (B.Parms <> nil), 'crate_2 with parms');
    if (B <> nil) and (B.Parms <> nil) then
    begin
      CheckNear(1, B.Parms.Parms[7], 'crate_2 shaderParm7 1 at the start');
      Activate('target_setshaderparm_1');
      CheckNear(0, B.Parms.Parms[7], 'target_setshaderparm set shaderParm7 0');
      Activate('target_setshaderparm_1');
      CheckNear(1, B.Parms.Parms[7], 'toggle: the next activation sets 1');
      Activate('target_setshadertime_1');
      Check(B.Parms.Parms[4] < 0, 'target_setshadertime: parm4 is minus the time');
      CheckNear(0.6, B.Parms.Parms[1], 'crate_2 _color green at the start');
      Activate('target_fadeentity_1');
      CheckEquals(1, Game.EntityFadeCount, 'a fade started');
      Step(0.5);
      CheckNear(0.6, B.Parms.Parms[2], 'half way through the fade (blue 0.2 -> 1)', 0.1);
      Step(0.6);
      CheckNear(1, B.Parms.Parms[2], 'fade end: blue 1');
      CheckNear(0.2, B.Parms.Parms[0], 'fade end: red 0.2');
      CheckEquals(0, Game.EntityFadeCount, 'the fade is over');
    end;

    { give, remove, show, keyval }
    Armor := Game.Armor;
    Activate('target_give_1');
    Check(Game.Armor > Armor, 'target_give gave the armor');
    Check(Game.Pdas.IndexOf('pda_test_admin') < 0, 'item_pda without pda_name gives no PDA');
    Check(Game.Carried.IndexOf('PDA') >= 0, 'target_give gave the PDA item');
    B := Map.FindBrush('crate_1');
    Check((B <> nil) and not B.Hidden, 'crate_1 shown before target_remove');
    Activate('target_remove_1');
    Check((B <> nil) and B.Hidden, 'target_remove hid crate_1');
    Activate('target_show_1');
    Check((B <> nil) and not B.Hidden, 'target_show showed it again');
    Activate('target_setkeyval_1');
    CheckEquals('KEYVAL', Game.FindEntity('panel_1').Value('gui_parm1'), 'target_setkeyval set the key');
    Check(Map.GuiSurfaces.Count > 0, 'live GUIs');
    if Map.GuiSurfaces.Count > 0 then
      CheckEquals('KEYVAL', Map.GuiSurfaces[Map.GuiSurfaces.Count - 1].Gui.StateValue('gui_parm1'),
        'the panel GUI shows the new key');

    { fov }
    CheckNear(0, Game.ViewFov, 'the default fov (0)');
    Activate('target_setfov_1');
    Step(0.5);
    CheckNear(75, Game.ViewFov, 'fov half way from 90 to 60', 2);
    Step(0.6);
    CheckNear(60, Game.ViewFov, 'fov 60');
    Activate('target_setfov_2');
    Step(0.6);
    CheckNear(0, Game.ViewFov, 'back to the default');

    { a demonic influence (target_setinfluence) }
    L := Map.FindLight('light_3');
    Check(L >= 0, 'light_3');
    Activate('target_setinfluence_1');
    Step(0.1);
    CheckEquals(1, Game.InfluenceLevel, 'influenceLevel 1');
    CheckEquals('textures/test/blood_blob', Game.InfluenceMaterial, 'the vision material');
    CheckNear(1, Game.InfluenceAlpha, 'the vision at full strength (no visionRadius)');
    Check(Game.FadeColor.W > 0, 'the white flash');
    Step(0.6);
    CheckNear(70, Game.ViewFov, 'the influence''s fov');
    if L >= 0 then
    begin
      Check((Map.Light(L).Shader <> nil) and (Map.Light(L).Shader.Name = 'lights/test_strobe'),
        'light_3 has its mat_demonic shader');
      CheckEquals('guis/test_status.gui', PanelGuiName, 'panel_1 shows its gui_demonic');
      CheckNear(1, Map.Light(L).Parms.Parms[0], 'light_3 turned red (color_demonic)', 0.01);
      CheckNear(0, Map.Light(L).Parms.Parms[2], 'no blue left in light_3', 0.01);
    end;
    Step(2);
    CheckEquals(0, Game.InfluenceLevel, 'the influence ended after its time');
    CheckEquals('', Game.InfluenceMaterial, 'no vision after it');
    CheckNear(0, Game.ViewFov, 'the default fov after it');
    if L >= 0 then
    begin
      CheckNear(1, Map.Light(L).Parms.Parms[2], 'light_3 blue again', 0.01);
      Check(Map.Light(L).Shader = nil, 'light_3 back to its default shader');
    end;
    CheckEquals('guis/test_panel.gui', PanelGuiName, 'panel_1 shows its gui again');

    { damage }
    Mon := nil;
    for Mon in Game.Monsters do
      if SameText(Mon.Model.Entity.Name, 'blob_1') then
        Break;
    Check((Mon <> nil) and SameText(Mon.Model.Entity.Name, 'blob_1'), 'blob_1');
    if Mon <> nil then
    begin
      Health := Mon.Health;
      Activate('target_damage_1');
      Check(Mon.Health < Health, 'target_damage hurt blob_1');
    end;

    { emails, PDAs, the end of the level }
    Activate('target_giveemail_1');
    CheckEquals(1, Game.Emails.Count, 'target_giveemail with a PDA');
    CheckEquals('test_email_extra', Game.Emails[0], 'the email');
    Eye := D3ToCge(Vector3(-220, -120, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.2);
    Check(Game.Pdas.IndexOf('pda_test_admin') >= 0, 'picking up item_pda_1 gives its pda_name');
    CheckEquals('', Game.EndLevelMap, 'no end level yet');
    Activate('target_endlevel_1');
    CheckEquals('testmap', Game.EndLevelMap, 'target_endlevel names the next map');
    L := Map.FindLight('light_1');
    Check(L >= 0, 'light_1');
    if L >= 0 then
    begin
      Activate('target_lightfadeout_1');
      Step(0.5);
      Check((Map.Light(L).Fade > 0.2) and (Map.Light(L).Fade < 0.8), 'light_1 fading out');
      Step(0.6);
      CheckNear(0, Map.Light(L).Fade, 'light_1 faded out', 0.05);
      Activate('target_lightfadein_1');
      Step(1.1);
      CheckNear(1, Map.Light(L).Fade, 'light_1 faded back in', 0.05);
    end;

    { the thrown weapon: createProjectile holds the grenade until a throw }
    Check(Game.Give('weapon', 'weapon_test_grenade'), 'the grenade weapon given');
    Check(Game.Give('ammo_test_grenades', '3'), 'grenades given');
    Game.SelectWeapon(3);
    Step(1.5);
    Check((Game.Weapon <> nil) and (Game.Weapon.DefName = 'weapon_test_grenade'), 'the grenade weapon raised');
    if (Game.Weapon <> nil) and (Game.Weapon.DefName = 'weapon_test_grenade') then
    begin
      Check(Game.Weapon.HeldProjectile <> nil, 'createProjectile holds a grenade');
      P := Game.Weapon.HeldProjectile;
      if P <> nil then
      begin
        Check(P.HeldByWeapon = Game.Weapon, 'held by the weapon');
        CheckNear(0, P.Velocity.Length, 'the held grenade does not move');
      end;
      Game.AttackOnce;
      Step(0.3);
      Check((P <> nil) and (P.HeldByWeapon = nil) and (P.Velocity.Length > 100), 'launchProjectiles threw the held grenade');
      Check(Game.Weapon.HeldProjectile = nil, 'nothing held right after the throw');
      Step(0.6);
      Check(Game.Weapon.HeldProjectile <> nil, 'the next grenade is held once idle again');
      { the switch drops the held grenade }
      Game.SelectWeapon(1);
      Step(1.5);
      Check((Game.Weapon <> nil) and (Game.Weapon.DefName = 'weapon_test_pistol'), 'back to the pistol');
    end;
  finally
    Game.Free;
    World.Free;
  end;
end;

procedure TestParticles;
var
  Decl: TD3ParticleDecl;
  S: TD3ParticleStage;
  Fx: TD3FxDecl;
  Em: TD3ParticleEmitter;
  Holder: TCastleTransform;
  Box: TBox3D;
  Axis: TD3Axis;
  SoftApp: TAppearanceNode;
  SoftField: TX3DField;
begin
  CheckEquals(7, Decls.DeclCount(dtParticle), 'particle decls indexed (particles/*.prt)');
  CheckEquals(1, Decls.DeclCount(dtFx), 'fx decls indexed (fx/*.fx)');

  { the steam vent: two stages }
  Decl := ParticleDecl('test_steam.prt');
  Check(Decl <> nil, 'test_steam.prt found (the extension is stripped)');
  if Decl = nil then
    Exit;
  Check(Decl = ParticleDecl('test_steam'), 'the same decl without the extension (cached)');
  CheckEquals(2, Decl.Stages.Count, 'test_steam: 2 stages');
  S := Decl.Stages[0];
  CheckEquals(20, S.Count, 'stage 0 count');
  CheckEquals('textures/particles/test_smoke', S.Material, 'stage 0 material');
  CheckNear(1.5, S.Time, 'stage 0 time');
  CheckEquals(0, S.Cycles, 'stage 0 cycles (forever)');
  Check(S.Distribution = pdCylinder, 'stage 0 cylinder distribution');
  CheckNear(4, S.DistParms[0], 'cylinder size x');
  CheckNear(0, S.DistParms[2], 'cylinder size z');
  Check(S.Direction = pdirCone, 'stage 0 cone direction');
  CheckNear(20, S.DirParm, 'cone angle');
  Check(S.Orientation = poView, 'stage 0 view oriented');
  CheckNear(50, S.Speed.From, 'speed from');
  CheckNear(20, S.Speed.To_, 'speed to');
  CheckNear(6, S.Size.From, 'size from');
  CheckNear(16, S.Size.To_, 'size to');
  CheckNear(30, S.Rotation.From, 'rotation from');
  CheckNear(-12, S.Gravity, 'gravity (negative: rising)');
  Check(not S.WorldGravity, 'local gravity');
  CheckNear(0.2, S.FadeIn, 'fadeIn');
  CheckNear(0.5, S.FadeOut, 'fadeOut');
  CheckNear(0.85, S.Color.Y, 'color green');
  CheckNear(0.6, S.Color.W, 'color alpha');
  CheckNear(2, S.Offset.Z, 'offset z');
  S := Decl.Stages[1];
  Check(S.Orientation = poAimed, 'stage 1 aimed');
  CheckNear(1, S.OrientParms[0], 'aimed trails');
  CheckNear(0.1, S.OrientParms[1], 'aimed trail time');
  Check(S.WorldGravity, 'stage 1 world gravity');
  CheckNear(200, S.Gravity, 'stage 1 gravity');
  CheckNear(1.5, S.Size.From, 'a plain size ("1.5"): from = to');
  CheckNear(1.5, S.Size.To_, 'a plain size: to');

  Decl := ParticleDecl('test_ring');
  Check(Decl <> nil, 'test_ring found');
  if Decl <> nil then
  begin
    S := Decl.Stages[0];
    Check(S.Orientation = poZ, 'test_ring: z oriented');
    CheckEquals(4, S.AnimationFrames, 'animationFrames');
    CheckNear(8, S.AnimationRate, 'animationRate');
    CheckNear(90, S.InitialAngle, 'initialAngle');
    CheckNear(0, S.Bunching, 'bunching 0');
  end;
  Check(ParticleDecl('no_such.prt') = nil, 'a missing particle decl is nil');

  { the FX }
  Fx := FxDecl('fx/test_blast');
  Check(Fx <> nil, 'fx/test_blast found');
  if Fx <> nil then
  begin
    CheckEquals(5, Fx.Actions.Count, 'fx: 5 actions');
    Check(Fx.Actions[0].Kind = fxLight, 'action 0: a light');
    CheckNear(1.2, Fx.Actions[0].Duration, 'light duration');
    CheckNear(0.7, Fx.Actions[0].LightColor.Y, 'light color');
    CheckNear(200, Fx.Actions[0].LightRadius, 'light radius');
    CheckNear(0.8, Fx.Actions[0].FadeOut, 'light fadeOut');
    Check(Fx.Actions[1].Kind = fxParticle, 'action 1: a particle');
    CheckEquals('test_explosion.prt', Fx.Actions[1].Data, 'the particle');
    Check(Fx.Actions[2].Kind = fxSound, 'action 2: a sound');
    CheckNear(0.05, Fx.Actions[2].Delay, 'sound delay');
    Check(Fx.Actions[3].Kind = fxModel, 'action 3: a particle model');
    CheckNear(0.3, Fx.Actions[3].Delay, 'model delay');
    CheckNear(2, Fx.Actions[3].Duration, 'model duration');
    CheckNear(8, Fx.Actions[3].Offset.Z, 'model offset');
  end;

  { soft particles (dhewm3's): the radius a stage fades over where it
    meets the world, and the appearance's effect }
  CheckNear(-2, ParticleDecl('test_steam').Stages[0].SofteningRadius, 'softeningRadius defaults to -2 (from the size)');
  CheckNear(0.8 * 16, ParticleDecl('test_steam').Stages[0].SoftRadius,
    'a view oriented stage fades over 0.8 of its biggest size');
  CheckNear(0, ParticleDecl('test_steam').Stages[1].SoftRadius, 'an aimed stage does not fade by itself');
  Decl := TD3ParticleDecl.Create;
  try
    Decl.Parse('{ count 1 time 1 size "4" to "10" aspect "2" orientation view material "textures/particles/test_smoke" } ' +
      '{ count 1 time 1 size "4" orientation z softeningRadius 5 material "textures/particles/test_smoke" } ' +
      '{ count 1 time 1 size "4" orientation view softeningRadius 0 material "textures/particles/test_smoke" }');
    CheckEquals(3, Decl.Stages.Count, 'three stages for the soft radius');
    CheckNear(0.8 * 10 * 2, Decl.Stages[0].SoftRadius, 'the aspect stretches the radius');
    CheckNear(5, Decl.Stages[1].SoftRadius, 'the softeningRadius key, whatever the orientation');
    CheckNear(0, Decl.Stages[2].SoftRadius, 'softeningRadius 0: no fade');
  finally
    Decl.Free;
  end;
  SoftApp := MaterialAppearance('textures/particles/test_smoke');
  try
    Check(SoftApp.AlphaMode = amBlend, 'the smoke material blends');
    SoftField := SoftenAppearance(SoftApp, 12);
    if SoftParticlesAvailable then
    begin
      Check(SoftField is TSFFloat, 'a blended appearance gets the fade''s radius field');
      if SoftField is TSFFloat then
      begin
        CheckNear(12, TSFFloat(SoftField).Value, 'the radius in the field');
        SetSoftRadius(SoftField, 0);
        Check(TSFFloat(SoftField).Value < 0.001, 'radius 0 turns the fade off (a tiny radius)');
      end;
      CheckEquals(1, SoftApp.FdEffects.Count, 'the fade is an effect of the appearance');
      Check(SoftenAppearance(SoftApp, 0) = nil, 'no radius: no effect');
    end else
      Check(SoftField = nil, 'without ScreenTexture.depth no effect');
  finally
    SoftApp.Free;
  end;
  SoftApp := MaterialAppearance('textures/test/wall');
  try
    Check(SoftenAppearance(SoftApp, 12) = nil, 'an opaque appearance does not fade');
  finally
    SoftApp.Free;
  end;

  { evaluation: a stage made here, one particle at a time }
  Holder := TCastleTransform.Create(nil);
  try
    Decl := TD3ParticleDecl.Create;
    try
      Decl.Parse('{ count 1 time 1 cycles 1 bunching 0 distribution rect 0 0 0 ' +
        'direction cone 0 speed "100" size "2" fadeIn 0 fadeOut 0 gravity 0 orientation z ' +
        'initialAngle 90 material "textures/particles/test_spark" }');
      CheckEquals(1, Decl.Stages.Count, 'parsed stage');
      Em := TD3ParticleEmitter.Create(Decl, 0);
      try
        Holder.Add(Em.Scene);
        Em.Origin := Vector3(100, 200, 0);
        Axis := IdentityAxis;
        Em.Axis := Axis;
        { age 0.5: the integrated speed is 100 * 0.5 along +z (Doom 3 up) }
        Em.Update(0.5, Axis);
        CheckEquals(1, Em.Live, 'one particle alive at 0.5 s');
        Box := Em.Scene.BoundingBox;
        CheckNear(100, Box.Center.X, 'particle x (the emitter origin)');
        CheckNear(-200, Box.Center.Z, 'particle z (CGE: minus Doom 3 y)');
        CheckNear(50, Box.Center.Y, 'particle height (speed * age)');
        CheckNear(4, Box.Size.X, 'a z-oriented quad 2 * size wide');
        CheckNear(0, Box.Size.Y, 'and flat');
        Em.Update(1.5, Axis);
        CheckEquals(0, Em.Live, 'dead after its time (one cycle)');
        Check(Em.Finished(1.5), 'finished');
        Check(not Em.Finished(0.5), 'not finished while alive');
      finally
        Em.Free;
      end;
      { gravity: z -= g * age * age }
      Decl.Parse('{ count 1 time 1 cycles 0 bunching 0 distribution rect 0 0 0 ' +
        'direction cone 0 speed "0" size "1" fadeIn 0 fadeOut 0 gravity 100 orientation view ' +
        'material "textures/particles/test_spark" }');
      Em := TD3ParticleEmitter.Create(Decl, 0);
      try
        Holder.Add(Em.Scene);
        Em.Update(0.5, Axis);
        CheckNear(-25, Em.Scene.BoundingBox.Center.Y, 'fallen by gravity * age^2');
        { cycles 0: alive again in the next cycle }
        Em.Update(2.25, Axis);
        CheckEquals(1, Em.Live, 'alive in the third cycle');
        CheckNear(-6.25, Em.Scene.BoundingBox.Center.Y, 'the cycle restarts the fall');
        Check(not Em.Finished(100), 'never finished (cycles 0)');
        Em.OneShot := True;
        Em.Update(2.25, Axis);
        CheckEquals(0, Em.Live, 'a one-shot plays one cycle');
        Check(Em.Finished(2.25), 'and is finished after it');
      finally
        Em.Free;
      end;
      { a trail: particles stay where the emitter was when they spawned }
      Decl.Parse('{ count 10 time 1 cycles 0 bunching 1 distribution rect 0 0 0 ' +
        'direction cone 0 speed "0" size "1" fadeIn 0 fadeOut 0 gravity 0 orientation view ' +
        'material "textures/particles/test_spark" }');
      Em := TD3ParticleEmitter.Create(Decl, 0);
      try
        Holder.Add(Em.Scene);
        Em.Origin := Vector3(0, 0, 0);
        Em.Update(0.25, Axis);
        CheckEquals(3, Em.Live, 'bunching: 3 of 10 spawned in the first quarter');
        Em.Origin := Vector3(500, 0, 0);
        Em.Update(0.55, Axis);
        CheckEquals(6, Em.Live, '6 spawned after half the time');
        Box := Em.Scene.BoundingBox;
        { view-oriented quads (the view along +x) have no x extent }
        CheckNear(0, Box.Data[0].X, 'the first particles stayed at the old origin');
        CheckNear(500, Box.Data[1].X, 'the new ones are at the new origin');
        Em.Stopped := True;
        Em.Update(1.5, Axis);
        CheckEquals(0, Em.Live, 'stopped: the old particles died, no new ones');
        Check(Em.Finished(1.5), 'a stopped emitter with no particles is finished');
      finally
        Em.Free;
      end;
      { entity color and fades }
      Decl.Parse('{ count 1 time 1 cycles 0 bunching 0 distribution rect 0 0 0 direction cone 0 ' +
        'speed "0" size "1" fadeIn 0.5 fadeOut 0 entityColor 1 orientation view ' +
        'material "textures/particles/test_spark" }');
      Em := TD3ParticleEmitter.Create(Decl, 0);
      try
        Holder.Add(Em.Scene);
        Em.Update(0.0, Axis);
        CheckEquals(0, Em.Live, 'fully faded (fadeIn, frac 0): not drawn');
        Em.Update(0.25, Axis);
        CheckEquals(1, Em.Live, 'half faded in: drawn');
        SkipParticles := True;
        Em.Update(0.25, Axis);
        CheckEquals(0, Em.Live, 'r_skipParticles: nothing');
        Check(not Em.Scene.Exists, 'the scene hidden');
        SkipParticles := False;
        Em.Enabled := False;
        Em.Update(0.25, Axis);
        CheckEquals(0, Em.Live, 'disabled: nothing');
        Em.Enabled := True;
        Em.Update(0.25, Axis);
        CheckEquals(1, Em.Live, 'enabled again');
      finally
        Em.Free;
      end;
    finally
      Decl.Free;
    end;
  finally
    Holder.Free;
  end;
end;

procedure TestParticleEntities;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye: TVector3;
  RemoveMe: TRemoveType;
  Steam, Ring: TD3EmitterEntity;
  FxEntity: TD3MapEntity;
  Em: TD3ParticleEmitter;
  BroadSame, BroadHits, BroadI: Integer;
  BroadA, BroadB: TVector3;
  BroadHit, BroadRay: Boolean;
  BroadDist, BroadDist2: Single;
  I, Trails, Wounds: Integer;
  M: TD3Monster;
  A: TD3Actor;

  procedure Step(const Seconds: Single);
  var
    T: Single;
  begin
    T := 0;
    while T < Seconds - 0.001 do
    begin
      Game.Update(0.05, Eye);
      RemoveMe := rtNone;
      Map.Update(0.05, RemoveMe);
      T := T + 0.05;
    end;
  end;

  function EmitterNamed(const Part: String): TD3ParticleEmitter;
  begin
    for Result in Game.Emitters do
      if Pos(Part, Result.Name) > 0 then
        Exit;
    Result := nil;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for particles');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    for A in Game.Actors do
      A.Thinking := False;
    for M in Game.Monsters do
      M.Dormant := True;
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.PlayerViewDir := D3ToCge(Vector3(1, 0, 0));

    { deform particle: emitbox_1's top (its skin's emitfrompoly) emits
      test_steam from its triangles, over the box at (20, 140, 10) }
    Check((Map.ParticleDeforms.Count = 1) and (Map.ParticleDeforms[0].EntityName = 'emitbox_1'),
      'a deform particle surface (emitbox_1)');
    if Map.ParticleDeforms.Count = 1 then
    begin
      CheckEquals('test_steam', Map.ParticleDeforms[0].Decl, 'its particle decl');
      CheckEquals(6, Length(Map.ParticleDeforms[0].Points), 'its top''s two triangles');
      if Length(Map.ParticleDeforms[0].Points) > 0 then
        CheckNear(10, Map.ParticleDeforms[0].Points[0].Z, 'on the box''s top (10 high)');
    end;
    CheckEquals(2, Game.EmitterEntities.Count, 'two emitter entities (func_emitter with .prt models)');
    if Game.EmitterEntities.Count <> 2 then
      Exit;
    Steam := Game.EmitterEntities[0];
    Ring := Game.EmitterEntities[1];
    CheckEquals('emitter_steam_1', Steam.Entity.Name, 'the steam vent');
    CheckEquals('emitter_ring_1', Ring.Entity.Name, 'the ring');
    Check(Steam.On, 'the steam is on');
    Check(not Ring.On, 'the ring is start_off');
    Check(Steam.Emitter.Persistent, 'entity emitters are kept');
    CheckVectorNear(Vector3(-180, -20, 4), Steam.Emitter.Origin, 'the steam at its entity origin (Doom 3)');
    Check(Steam.Emitter.Scene.Parent = Map, 'the emitter scene is in the map');
    Step(1);
    Check(Steam.Emitter.Live > 0, Format('steam particles alive (%d)', [Steam.Emitter.Live]));
    CheckEquals(0, Ring.Emitter.Live, 'no ring particles while off');
    { activation toggles it (idFuncEmitter) }
    Game.Activate(Ring.Entity);
    Check(Ring.On, 'activated: on');
    Step(0.5);
    CheckEquals(1, Ring.Emitter.Live, 'the ring (count 1) shows');
    CheckNear(560, Ring.Emitter.Scene.BoundingBox.Center.X, 'the ring over its entity');
    Game.Activate(Ring.Entity);
    Check(not Ring.On, 'activated again: off');
    Step(0.1);
    CheckEquals(0, Ring.Emitter.Live, 'and gone');

    { the FX entity }
    FxEntity := nil;
    for I := 0 to Map.MapFile.Entities.Count - 1 do
      if Map.MapFile.Entities[I].Name = 'fx_test_1' then
        FxEntity := Map.MapFile.Entities[I];
    Check(FxEntity <> nil, 'fx_test_1 exists');
    if FxEntity = nil then
      Exit;
    CheckEquals(0, Game.Fx.Count, 'no fx playing at first');
    Game.Activate(FxEntity);
    CheckEquals(1, Game.Fx.Count, 'activating func_fx plays its fx');
    Step(0.1);
    Check(Game.Fx[0].Actions[0].Started, 'the light action started');
    Check(Game.Fx[0].Actions[0].Light <> nil, 'a light in the map');
    Check(Game.Fx[0].Actions[0].Light.Parent = Map, 'added to the map');
    CheckVectorNear(D3ToCge(Vector3(400, -60, 40)), Game.Fx[0].Actions[0].Light.Translation, 'at the entity');
    Check(Game.Fx[0].Actions[0].Light.Intensity > 0.9, 'faded in (fadeIn 0.05)');
    Check(EmitterNamed('fx/test_blast') <> nil, 'the explosion particles emitted');
    Check(not Game.Fx[0].Actions[3].Started, 'the steam model waits for its delay (0.3)');
    Step(0.3);
    Check(Game.Fx[0].Actions[3].Started, 'the steam model started');
    Check(Game.Fx[0].Actions[3].Emitter <> nil, 'as an emitter');
    Check(not Game.Fx[0].Actions[3].Emitter.OneShot, 'that repeats for its duration');
    { a model whose particles end before the action's duration (a set
      number of cycles; here one cycle, long ago) stays until the action ends: the
      action still points at it }
    Game.Fx[0].Actions[3].Emitter.OneShot := True;
    Game.Fx[0].Actions[3].Emitter.StartTime := Game.Fx[0].Actions[3].Emitter.StartTime - 100;
    Step(0.5);
    Check(Game.Fx[0].Actions[3].Emitter.Finished(Game.Time), 'the fx model''s particles ended');
    Check(Game.Emitters.IndexOf(Game.Fx[0].Actions[3].Emitter) >= 0,
      'an fx action''s finished emitter is kept while the action points at it');
    Check(Game.Fx[0].Actions[0].Light.Intensity < 0.9, Format('the light fades out over its last 0.8 s (%.2f)',
      [Game.Fx[0].Actions[0].Light.Intensity]));
    Step(0.5);
    Check(Game.Fx[0].Actions[0].Done, 'the light action is done after 1.2 s');
    Check(Game.Fx[0].Actions[0].Light = nil, 'the light removed');
    Step(1.2);
    CheckEquals(0, Game.Fx.Count, 'the fx is over after its last action (0.3 + 2 s)');
    Check(EmitterNamed('fx/test_blast') = nil, 'its emitters are gone');

    { the collision first pass (bounding boxes of the map's scenes) gives
      the world's own answers }
    BroadSame := 0;
    BroadHits := 0;
    for BroadI := 1 to 400 do
    begin
      BroadA := D3ToCge(Vector3(-240 + (BroadI * 37) mod 1100, -330 + (BroadI * 53) mod 660, 10 + (BroadI * 11) mod 150));
      BroadB := BroadA + D3ToCge(Vector3(((BroadI * 7) mod 120) - 60, ((BroadI * 13) mod 120) - 60, ((BroadI * 5) mod 60) - 30));
      Game.Broadphase := True;
      BroadHit := Game.MapSegmentCollision(BroadA, BroadB);
      BroadRay := Game.MapRayDown(BroadA, 300, BroadDist);
      Game.Broadphase := False;
      if (BroadHit = Game.MapSegmentCollision(BroadA, BroadB)) and
         (BroadRay = Game.MapRayDown(BroadA, 300, BroadDist2)) and
         ((not BroadRay) or (Abs(BroadDist - BroadDist2) < 0.01)) then
        Inc(BroadSame);
      if BroadHit then
        Inc(BroadHits);
    end;
    Game.Broadphase := True;
    CheckEquals(400, BroadSame, 'segment and floor ray queries: the same with the bounding box first pass');
    Check((BroadHits > 20) and (BroadHits < 380), Format('some of the segments hit (%d)', [BroadHits]));

    { the pistol's muzzle smoke }
    Step(0.6);
    Check((Game.Weapon <> nil) and (Game.Weapon.Status = wsReady), 'the pistol is ready');
    Check(EmitterNamed('smoke_muzzle') = nil, 'no muzzle smoke before a shot');
    Game.AttackOnce;
    Step(0.2);
    Em := EmitterNamed('smoke_muzzle');
    Check(Em <> nil, 'a shot emits smoke_muzzle');
    if Em <> nil then
    begin
      Check(Em.OneShot, 'a one-shot smoke');
      Check(Em.Live > 0, 'with particles');
      Check((Em.Origin - Vector3(420, -250, PlayerEyeHeight)).Length < 60, 'near the muzzle');
    end;
    { the bullet hit the east wall: sparks (smoke_detonate) }
    Check(EmitterNamed('smoke_detonate') <> nil, 'the bullet''s smoke_detonate on the wall');
    Step(1.5);
    Check(EmitterNamed('smoke_muzzle') = nil, 'the smoke is freed when done');

    { a monster's projectile trails smoke_fly: a fresh game, the player
      on room B's floor below blob_scripted_1's balcony (like TestProjectiles) }
    FreeAndNil(Game);
    FreeAndNil(World);
    World := TCastleRootTransform.Create(nil);
    Map := TDoom3Map.Create(World);
    World.Add(Map);
    Check(Map.LoadMap('testmap'), 'load testmap again');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    for M in Game.Monsters do
      if M.Actor = nil then
        M.Dormant := True;
    Eye := D3ToCge(Vector3(560, 300, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Trails := 0;
    Wounds := 0;
    for I := 1 to 40 do
    begin
      Game.Update(0.1, Eye);
      RemoveMe := rtNone;
      Map.Update(0.1, RemoveMe);
      if EmitterNamed('smoke_fly') <> nil then
        Inc(Trails);
      if EmitterNamed('smoke_wound_flesh') <> nil then
        Inc(Wounds);
    end;
    Check(Game.ProjectilesLaunched > 0, 'a projectile was thrown');
    Check(Trails > 0, 'a thrown ball trails smoke_fly particles');
    Check(Game.Health < 100, 'the ball hit the player');
    Check(Wounds > 0, 'the hit emitted the player''s smoke_wound_flesh (a short one-shot)');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ RoQ videos (Doom3Roq): video/test.roq of the test PK4 (cells, unchanged
  blocks keeping the frame before the previous, motion), the videomap
  material, a GUI background showing it }
procedure TestRoq;
var
  V: TD3RoqVideo;
  M: TD3Material;
  Gui: TD3Gui;
  Img: TRGBAlphaImage;

  { 'r', 'g', 'b' (the strongest channel) of a pixel (y down) }
  function ColorAt(const Image: TRGBAlphaImage; const X, Y: Integer): Char;
  var
    P: PVector4Byte;
  begin
    P := Image.PixelPtr(X, Image.Height - 1 - Y);
    if (P^.X > P^.Y) and (P^.X > P^.Z) then
      Result := 'r'
    else
    if P^.Y > P^.Z then
      Result := 'g'
    else
      Result := 'b';
  end;

begin
  V := RoqVideo('video/test.roq') as TD3RoqVideo;
  Check(V <> nil, 'video/test.roq loads');
  if V = nil then
    Exit;
  CheckEquals(32, V.Width, 'video width');
  CheckEquals(16, V.Height, 'video height');
  CheckEquals(4, V.FrameCount, 'video frames');
  CheckEquals(30, V.Fps, 'video fps');
  V.SeekTime(0, False);
  CheckEquals(0, V.Frame, 'frame 0');
  Check((ColorAt(V.Image, 4, 4) = 'r') and (ColorAt(V.Image, 20, 12) = 'b'), 'frame 0: red | blue (cells)');
  V.SeekTime(1.01 / 30, False);
  Check((ColorAt(V.Image, 4, 4) = 'g') and (ColorAt(V.Image, 20, 12) = 'b'), 'frame 1: green | unchanged blue');
  V.SeekTime(2.01 / 30, False);
  Check((ColorAt(V.Image, 4, 4) = 'r') and (ColorAt(V.Image, 20, 12) = 'b'),
    'frame 2: unchanged blocks keep the frame before the previous');
  V.SeekTime(3.01 / 30, False);
  Check((ColorAt(V.Image, 4, 4) = 'g') and (ColorAt(V.Image, 20, 12) = 'r'),
    'frame 3: the right half moved from the previous frame''s left (motion)');
  V.SeekTime(0.5, True);
  CheckEquals(15 mod 4, V.Frame, 'looping: frame 15 of 4 is 3');
  V.SeekTime(0.5, False);
  CheckEquals(3, V.Frame, 'not looping: the last frame stays');
  CheckNear(4 / 30, V.Duration, 'video duration');

  M := Decls.Material('video/test_video');
  CheckEquals('video/test.roq', M.VideoMap, 'videomap material');
  Check(not M.VideoLoop, 'videomap without loop');

  { a GUI background from the state, at the video's time }
  Gui := TD3Gui.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 backcolor 0, 0, 0, 1 ' +
      'windowDef Vid { rect 0, 0, 640, 480 background "gui::vid" matcolor 1, 1, 1, 1 } }'), 'video GUI');
    Gui.SetState('vid', 'video/test_video');
    RoqClock := 10;
    RoqResetTime('video/test.roq');
    Img := RenderGui(Gui, nil);
    try
      Check(Gui.HasVideo, 'the GUI drew a video');
      Check((ColorAt(Img, Img.Width div 8, Img.Height div 4) = 'r') and
        (ColorAt(Img, Img.Width * 7 div 8, Img.Height * 3 div 4) = 'b'), 'the GUI shows frame 0 after a reset');
    finally
      Img.Free;
    end;
    RoqClock := 10 + 3.01 / 30;
    Img := RenderGui(Gui, nil);
    try
      Check(ColorAt(Img, Img.Width * 7 div 8, Img.Height * 3 div 4) = 'r', 'the GUI shows frame 3 0.1 s later');
    finally
      Img.Free;
    end;
  finally
    Gui.Free;
  end;
  RoqClock := 0;
end;

{ Bink videos (Doom3Bink, Doom 3 BFG's videos): video/test_bink.bik of the
  test PK4 (written by tools/make_test_pk4.py: fill, pattern, raw and skip
  blocks, the planes' V before U), opened by its .roq name like
  idCinematic does on BFG data }
procedure TestBink;
var
  V: TD3Video;
  Img: TRGBAlphaImage;

  function Pixel(const X, Y: Integer): String;
  var
    P: PVector4Byte;
  begin
    P := Img.PixelPtr(X, Img.Height - 1 - Y);
    Result := Format('%d %d %d', [P^.X, P^.Y, P^.Z]);
  end;

begin
  V := RoqVideo('video/test_bink.roq');
  Check(V is TD3BinkVideo, 'video/test_bink.roq opens the .bik');
  if not (V is TD3BinkVideo) then
    Exit;
  CheckEquals(16, V.Width, 'Bink width');
  CheckEquals(16, V.Height, 'Bink height');
  CheckEquals(2, V.FrameCount, 'Bink frames');
  CheckEquals(30, Round(V.FrameRate), 'Bink frame rate');
  V.SeekTime(0, False);
  Img := V.Image;
  CheckEquals(0, V.Frame, 'Bink frame 0');
  { BT.601 video range: 200 -> 214, 250 -> 255, 50 -> 40 }
  CheckEquals('214 214 214', Pixel(0, 0), 'Bink fill block');
  CheckEquals('255 255 255', Pixel(8, 0), 'Bink pattern block, bit 1');
  CheckEquals('40 40 40', Pixel(9, 0), 'Bink pattern block, bit 0');
  CheckEquals('40 40 40', Pixel(8, 1), 'Bink pattern block, next row');
  { raw: 20 + 3 * 19 = 77 -> 71 }
  CheckEquals('71 71 71', Pixel(3, 10), 'Bink raw block');
  CheckEquals('98 98 98', Pixel(12, 12), 'Bink fill block 100');
  V.SeekTime(1 / 30, False);
  Img := V.Image;
  CheckEquals(1, V.Frame, 'Bink frame 1');
  { the skipped block keeps 200 under V 200 }
  CheckEquals('255 156 214', Pixel(0, 0), 'Bink skip block, V plane');
  CheckEquals('115 0 0', Pixel(12, 12), 'Bink fill 16, V plane');
  { looping: frame 2 is frame 0 again }
  V.SeekTime(2 / 30, True);
  Img := V.Image;
  CheckEquals(0, V.Frame, 'Bink loops');
  CheckEquals('98 98 98', Pixel(12, 12), 'Bink frame 0 after a loop');
end;

{ CD3_ROQ_DUMP=<file.roq or .bik>: decode a RoQ or Bink video, save frames
  0, 30, 90 as <file>_<frame>.png (checking the decoders on retail videos;
  CD3_ROQ_FRAMES=a,b,c other frames) }
procedure DumpRoq(const FileName: String);
var
  V: TD3Video;
  S: TFileStream;
  F: Integer;
  Frames: TStringList;
  Ok: Boolean;
  T: QWord;
begin
  if LowerCase(ExtractFileExt(FileName)) = '.bik' then
    V := TD3BinkVideo.Create
  else
    V := TD3RoqVideo.Create;
  S := TFileStream.Create(FileName, fmOpenRead);
  Frames := TStringList.Create;
  try
    if V is TD3BinkVideo then
      Ok := TD3BinkVideo(V).LoadFromStream(S)
    else
      Ok := TD3RoqVideo(V).LoadFromStream(S);
    if not Ok then
    begin
      Writeln('Not a video: ', FileName);
      Exit;
    end;
    Writeln(Format('Video %s: %d x %d, %.2f fps, %d frames', [FileName, V.Width, V.Height, V.FrameRate, V.FrameCount]));
    Frames.CommaText := GetEnvironmentVariable('CD3_ROQ_FRAMES');
    if Frames.Count = 0 then
      Frames.CommaText := '0,30,90';
    T := GetTickCount64;
    for F := 0 to Frames.Count - 1 do
    begin
      V.SeekTime(StrToInt(Frames[F]) / V.FrameRate, False);
      SaveImage(V.Image, ChangeFileExt(FileName, '') + '_' + IntToStr(V.Frame) + '.png');
    end;
    Writeln(Format('Decoded up to frame %d in %.2f s', [V.Frame, (GetTickCount64 - T) / 1000]));
  finally
    Frames.Free;
    S.Free;
    V.Free;
  end;
end;

{ sys.spawn: a monster made by a script has its model and AI, a projectile
  flies. }
procedure TestScriptSpawn;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye: TVector3;
  I, Monsters, Models: Integer;
  ME: TD3ModelEntity;
  RemoveMe: TRemoveType;
  SL: TD3ScriptLight;
  Field: TX3DField;
  B: TD3BrushEntity;
  BoundTrig: TD3Trigger;
  TrigY, LiftY, Moved: Single;

  { sys.setShaderParm: the global shader parameters every material reads
    (lights/test_global on light_1 fades with global0) }
  procedure TestShaderGlobals;
  var
    L, J: Integer;
    OldShader: String;
    Info: TD3LightInfo;
    Expr: TD3Expr;
  begin
    Expr := ParseD3ExpressionString('parm0 * global0', nil);
    try
      Check(Expr.UsesTime, 'an expression with a global changes any time');
      Check(not Expr.IsConstant, 'an expression with a global isn''t constant');
    finally
      Expr.Free;
    end;
    for J := 0 to 7 do
      CheckNear(0, D3ShaderGlobals[J], 'the globals are 0 at the map''s start');
    L := Map.FindLight('light_1');
    Check(L >= 0, 'light_1 for the shader globals');
    if L < 0 then
      Exit;
    OldShader := '';
    if Map.Light(L).Shader <> nil then
      OldShader := Map.Light(L).Shader.Name;
    Map.SetLightShader(L, 'lights/test_global');
    Check(Map.Light(L).Animated, 'a light shader with a global is evaluated every frame');
    Game.Update(0.05, Eye);
    Map.Update(0.05, RemoveMe);
    CheckVectorNear(TVector3.Zero, Map.Light(L).Color, 'global0 0: lights/test_global is black', 0.001);
    Game.RunScriptFunction('test_shader_global');
    for J := 1 to 8 do
    begin
      Game.Update(0.05, Eye);
      Map.Update(0.05, RemoveMe);
    end;
    CheckNear(0.5, D3ShaderGlobals[0], 'the script ramped global0 to 0.5');
    Info := Map.Light(L);
    CheckNear(0.5 * Info.Parms.Parms[0] * Info.Fade * Info.Tint.X, Info.Color.X,
      'global0 0.5: the light at half its color', 0.002);
    Check(Info.Color.X > 0.01, 'the light is lit');
    Check(Pos(#10 + 'sglobals' + #9 + '0.5' + #9, Game.SaveState('testmap')) > 0, 'the saved game has the globals');
    Game.SetShaderGlobal(0, 0);
    Map.SetLightShader(L, OldShader);
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for sys.spawn');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Eye := D3ToCge(Vector3(-200, -100, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Eye);
    Monsters := Game.Monsters.Count;
    Models := Map.Models.Count;
    Check(Game.FindEntity('blob_spawned_1') = nil, 'nothing spawned yet');
    Game.RunScriptFunction('test_spawn');
    for I := 1 to 4 do
    begin
      Game.Update(0.05, Eye);
      Map.Update(0.05, RemoveMe);
    end;
    Check(Game.FindEntity('blob_spawned_1') <> nil, 'the script''s monster is an entity');
    CheckEquals(Models + 1, Map.Models.Count, 'it has an md5 model');
    CheckEquals(Monsters + 1, Game.Monsters.Count, 'it is a monster');
    ME := Map.FindModelEntity('blob_spawned_1');
    Check(ME <> nil, 'find the spawned model');
    if ME <> nil then
    begin
      CheckVectorNear(D3ToCge(Vector3(420, -100, 0)), ME.Holder.Translation, 'the script placed it', 1);
      Check(Game.Monsters[Game.Monsters.Count - 1].Actor <> nil, 'it runs its AI script');
      CheckEquals('monster_test', ME.Entity.Value('scriptobject'), 'it has its entityDef''s keys');
    end;
    Check(Game.FindEntity('ball_spawned_1') <> nil, 'the script''s projectile is an entity');
    Check(Game.Projectiles.Count > 0, 'the projectile flies');

    { a trigger volume a script binds to a mover rides with it, and stays
      where it is once unbound }
    BoundTrig := nil;
    for I := 0 to Game.Triggers.Count - 1 do
      if Game.Triggers[I].Entity.Name = 'trigger_flashlight_1' then
        BoundTrig := Game.Triggers[I];
    Check(BoundTrig <> nil, 'find trigger_flashlight_1');
    if (BoundTrig <> nil) and (Map.FindBrush('lift_1') <> nil) then
    begin
      Game.RunScriptFunction('test_bind_trigger');
      Game.Update(0.05, Eye);
      Check(BoundTrig.Master = Map.FindBrush('lift_1').Scene, 'the script bound the trigger volume to the lift');
      TrigY := BoundTrig.Box.Data[0].Y;
      LiftY := Map.FindBrush('lift_1').Scene.Translation.Y;
      Moved := 0;
      for I := 1 to 40 do
      begin
        Game.Update(0.05, Eye);
        Moved := Max(Moved, Abs(Map.FindBrush('lift_1').Scene.Translation.Y - LiftY));
        CheckNear(Map.FindBrush('lift_1').Scene.Translation.Y - LiftY, BoundTrig.Box.Data[0].Y - TrigY,
          'the bound trigger volume rides with the lift', 0.01);
      end;
      Check(Moved > 16, 'the lift moved meanwhile');
      Check(Pos(#10 + 'tbind' + #9 + 'trigger_flashlight_1' + #9 + 'lift_1' + #9, Game.SaveState('testmap')) > 0,
        'the saved game has the trigger''s binding');
      Game.RunScriptFunction('test_unbind_trigger');
      Game.Update(0.05, Eye);
      Check(BoundTrig.Master = nil, 'the script unbound the trigger volume');
      TrigY := BoundTrig.Box.Data[0].Y;
      LiftY := Map.FindBrush('lift_1').Scene.Translation.Y;
      Moved := 0;
      for I := 1 to 40 do
      begin
        Game.Update(0.05, Eye);
        Moved := Max(Moved, Abs(Map.FindBrush('lift_1').Scene.Translation.Y - LiftY));
      end;
      Check(Moved > 16, 'the lift moved on');
      CheckNear(TrigY, BoundTrig.Box.Data[0].Y, 'the unbound trigger volume stays', 0.01);

      { bound to a joint of a model: it rides with the walker }
      ME := Map.FindModelEntity('test_walker_1');
      Check(ME <> nil, 'find test_walker_1');
      if ME <> nil then
      begin
        Game.RunScriptFunction('test_bind_trigger_joint');
        Game.Update(0.05, Eye);
        Map.Update(0.05, RemoveMe);
        Check(BoundTrig.Master = ME.Holder, 'the script bound the trigger volume to the walker''s joint');
        CheckEquals('body', BoundTrig.Joint, 'the joint');
        TrigY := BoundTrig.Box.Data[0].X;
        LiftY := ME.Holder.Translation.X;
        Game.Activate(Game.FindEntity('test_walker_1'));
        for I := 1 to 60 do
        begin
          Game.Update(0.05, Eye);
          Map.Update(0.05, RemoveMe);
        end;
        Game.Update(0.05, Eye);
        Moved := ME.Holder.Translation.X - LiftY;
        Check(Moved > 60, 'the walker walked east');
        CheckNear(Moved, BoundTrig.Box.Data[0].X - TrigY, 'the trigger volume rides with the walker''s joint', 12);
        Check(Pos(#9 + 'body' + #9 + '0', Game.SaveState('testmap')) > 0, 'the saved game has the joint');
        Game.RunScriptFunction('test_unbind_trigger');
        Game.Update(0.05, Eye);
      end;
    end;

    TestShaderGlobals;

    { a light a script spawns: placed, colored, faded out }
    Check(Game.ScriptLightOf('light_spawned_1') = nil, 'no script light yet');
    Game.RunScriptFunction('test_spawn_light');
    Game.Update(0.05, Eye);
    SL := Game.ScriptLightOf('light_spawned_1');
    Check(SL <> nil, 'the script spawned a light');
    if SL <> nil then
    begin
      Check(SL.Light.Exists, 'the script light is on');
      CheckVectorNear(D3ToCge(Vector3(420, -100, 64)), SL.Light.Translation, 'the script placed the light', 0.01);
      CheckVectorNear(Vector3(0, 1, 0), SL.Light.Color, 'setColor made it green', 0.01);
      { a light volume like the map's: a box of the "light" key's size
        around the place setOrigin gave it (its matrix follows) }
      Check(SL.Volume, 'the script light is a light volume');
      { its shader's images from the map's atlas (no shader: the default
        point light's), not the measured profile }
      if LightAtlasOn then
      begin
        Field := SL.Light.InternalLightNode.Field('d3_light_tile_');
        Check((Field is TSFVec4f) and (TSFVec4f(Field).Value.Z > 0), 'the script light has its image''s tile');
        Field := SL.Light.InternalLightNode.Field('d3_light_ftile_');
        Check((Field is TSFVec4f) and (TSFVec4f(Field).Value.Z > 0), 'the script light has its falloff image''s tile');
        Check(Map.DynamicLightTiles > 0, 'the map counts it');
        CheckVectorNear(Vector3(1, 1, 1), SL.Tint, 'no tint: the image''s colors are in the shader', 0.001);
      end;
      CheckNear(200, SL.VolumeRadius, 'its radius is the "light" key', 0.01);
      { the script moved it after this frame's UpdateScriptLights }
      Game.Update(0.05, Eye);
      Field := SL.Light.InternalLightNode.Field('d3_light_matrix_');
      Check(Field is TSFMatrix4f, 'the script light has its volume matrix');
      if Field is TSFMatrix4f then
      begin
        CheckVectorNear(Vector3(0.5, 0.5, 0.5),
          LightTexCoord(TSFMatrix4f(Field).Value, D3ToCge(Vector3(420, -100, 64))),
          'the volume is centered where the script placed the light', 0.01);
        CheckVectorNear(Vector3(1, 0.5, 0.5),
          LightTexCoord(TSFMatrix4f(Field).Value, D3ToCge(Vector3(620, -100, 64))),
          'the volume reaches 200 units', 0.01);
      end;
      for I := 1 to 7 do
        Game.Update(0.05, Eye);
      Check(SL.Fade < 0.99, 'fadeOutLight dims it');
      for I := 1 to 6 do
        Game.Update(0.05, Eye);
      Check(not SL.Light.Exists, 'faded out, the light is off');
    end;

    { a mover a script spawns: setModel gives it a .proc model, move
      events move it, remove frees its nodes }
    Check(Map.FindBrush('mover_spawned_1') = nil, 'no spawned mover yet');
    Game.RunScriptFunction('test_spawn_mover');
    Game.Update(0.05, Eye);
    B := Map.FindBrush('mover_spawned_1');
    Check(B <> nil, 'the script spawned a mover');
    if B <> nil then
    begin
      Check(B.Spawned, 'it is marked spawned');
      Check(not B.Scene.BoundingBox.IsEmpty, 'setModel gave it crate_1''s surfaces');
      CheckNear(300, CgeToD3(B.Scene.Translation).X, 'setOrigin placed it', 1);
      for I := 1 to 4 do
        Game.Update(0.05, Eye);
      CheckNear(32, CgeToD3(B.Scene.Translation).Z, 'move( UP, 64 ) is halfway after 0.25 s', 12);
      for I := 1 to 16 do
        Game.Update(0.05, Eye);
      CheckNear(64, CgeToD3(B.Scene.Translation).Z, 'it moved 64 up', 0.5);
      for I := 1 to 8 do
        Game.Update(0.05, Eye);
      Check(not B.Scene.Exists, 'remove hid it');
      Check((B.Scene.RootNode = nil) or (B.Scene.RootNode.FdChildren.Count = 0), 'remove freed its nodes');
    end;
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ What the route playthroughs logged as not supported: a map's own monster
  def (not named monster_*) activated, idPhantomObjects, and sys.spawn of
  a particle emitter and of a static model. }
procedure TestActivationsAndSpawns;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye, Before: TVector3;
  I, Monsters, Emitters: Integer;
  E: TD3MapEntity;
  Mov: TD3Moveable;
  Em: TD3EmitterEntity;
  B: TD3BrushEntity;
  Found: Boolean;
  Mon: TD3Monster;
  Saved: String;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for activations and spawns');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := True;
    Game.God := True;
    Eye := D3ToCge(Vector3(300, -300, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Eye);

    { a monster by its script object }
    E := Game.FindEntity('mapdef_blob_1');
    Check(E <> nil, 'mapdef_blob_1 is in the map');
    if E <> nil then
    begin
      Check(D3IsMonster(E), 'an idAI with a monster''s script object is a monster');
      Check(not D3IsMonster(Game.FindEntity('test_walker_1')), 'a character is not');
      Check(D3IsMonster(Game.FindEntity('blob_1')), 'a monster_* class is');
      Check(Map.FindModelEntity('mapdef_blob_1').Hidden, 'it is hidden until its script shows it');
      { its AI script runs (a monster's script object): it is one of the
        game's monsters, with its actor }
      Found := False;
      for Mon in Game.Monsters do
        if (Mon.Model.Entity = E) and (Mon.Actor <> nil) then
          Found := True;
      Check(Found, 'mapdef_blob_1 is a monster with its AI script');
      Monsters := Game.Monsters.Count;
      Game.Activate(E);
      CheckEquals(Monsters, Game.Monsters.Count, 'activating it makes no second monster');
    end;

    { idPhantomObjects throws its target at the player }
    E := Game.FindEntity('phantom_1');
    Mov := Game.MoveableOf(Game.FindEntity('moveable_barrel_1'));
    Check((E <> nil) and (Mov <> nil), 'phantom_1 and its moveable');
    if (E <> nil) and (Mov <> nil) then
    begin
      Check(Game.MiscOf(E) <> nil, 'idPhantomObjects is spawned');
      Before := Mov.Origin;
      Game.Activate(E);
      Check(Game.MiscOf(E).On, 'activated, it runs');
      Game.Update(0.05, Eye);
      Check(Mov.Velocity.Length < 1, 'not thrown before shake_time');
      for I := 1 to 6 do
        Game.Update(0.05, Eye);
      Check(Mov.Velocity.Length > 300, 'thrown at its speed');
      Check(TVector3.DotProduct(Mov.Velocity, CgeToD3(Eye) - Before) > 0, 'towards the player');
      Check(Mov.CanDamage, 'it can hurt (idMoveable::EnableDamage)');
      Check(not Game.MiscOf(E).On, 'all thrown: done');
    end;

    { sys.spawn of a particle emitter and of a static model }
    Emitters := Game.EmitterEntities.Count;
    Game.RunScriptFunction('test_spawn_effect');
    Game.Update(0.05, Eye);
    CheckEquals(Emitters + 1, Game.EmitterEntities.Count, 'the script spawned an emitter entity');
    Em := nil;
    for I := 0 to Game.EmitterEntities.Count - 1 do
      if Game.EmitterEntities[I].Entity = Game.FindEntity('emitter_spawned_1') then
        Em := Game.EmitterEntities[I];
    Check(Em <> nil, 'emitter_spawned_1 has its emitter');
    if Em <> nil then
    begin
      CheckVectorNear(Vector3(420, -100, 40), Em.Emitter.Origin, 'setOrigin placed the emitter');
      Check(Em.On and Em.Emitter.Enabled, 'show turned it on');
      CheckNear(Game.Time, Em.Emitter.StartTime, 'its time offset is minus the time it starts from', 0.11);
    end;
    { sys.spawn of an idAI with a static model (the guardian's spawner):
      a model entity with a skeleton of one joint, the static model under
      its holder, a monster with its AI script; ignoreDamage / allowDamage }
    Monsters := Game.Monsters.Count;
    Game.RunScriptFunction('test_spawn_static_ai');
    Game.Update(0.05, Eye);
    Game.Update(0.05, Eye);
    Check(Map.FindModelEntity('static_ai_1') <> nil, 'the script spawned an AI with a static model');
    if Map.FindModelEntity('static_ai_1') <> nil then
    begin
      CheckEquals(0, Map.FindModelEntity('static_ai_1').Instance.Model.Meshes.Count, 'its skeleton has no meshes');
      CheckEquals(2, Map.FindModelEntity('static_ai_1').Holder.Count, 'its holder has the skeleton''s scene and the static model');
      Check(not Map.FindModelEntity('static_ai_1').Holder[1].BoundingBox.IsEmpty, 'the static model has surfaces');
      CheckNear(460, CgeToD3(Map.FindModelEntity('static_ai_1').Holder.Translation).X, 'setOrigin placed it', 1);
      CheckEquals(Monsters + 1, Game.Monsters.Count, 'it is a monster');
      Mon := Game.Monsters[Game.Monsters.Count - 1];
      Check((Mon.Model = Map.FindModelEntity('static_ai_1')) and (Mon.Actor <> nil), 'with its AI script');
      CheckNear(24, Mon.Radius, 'as wide as its combat box');
      Check(Mon.NoDamage, 'its script''s ignoreDamage');
      Game.DamageMonster(Mon, 20, '', Vector3(1, 0, 0));
      CheckEquals(30, Mon.Health, 'nothing hurts it');
      Game.RunScriptFunction('test_static_ai_allow');
      Game.Update(0.05, Eye);
      Check(not Mon.NoDamage, 'allowDamage');
      Game.DamageMonster(Mon, 20, '', Vector3(1, 0, 0));
      CheckEquals(10, Mon.Health, 'now it is hurt');
    end;
    B := Map.FindBrush('static_spawned_1');
    Check(B <> nil, 'the script spawned a static model');
    if B <> nil then
    begin
      Check(B.Spawned, 'it is marked spawned');
      Check(not B.Scene.BoundingBox.IsEmpty, 'it has the barrel''s surfaces');
      Check(not B.Scene.Collides, 'it doesn''t collide');
      CheckNear(460, CgeToD3(B.Scene.Translation).X, 'setOrigin placed it', 1);
    end;

    { a saved game has what scripts spawned: after a load (the map loaded
      and spawned again) they are there again, with the same handles, where
      they were, and ignoreDamage holds (static_ai_1 takes damage again
      above: its script ignores it once more) }
    for Mon in Game.Monsters do
      if Mon.Model.Entity.Name = 'static_ai_1' then
        Mon.NoDamage := True;
    Monsters := Game.Monsters.Count;
    Emitters := Game.EmitterEntities.Count;
    Saved := Game.SaveState('testmap');
    Check(Pos('spawned'#9, Saved) > 0, 'the saved game lists the spawned entities');
    FreeAndNil(Game);
    Check(Map.LoadMap('testmap'), 'load testmap again for the saved game');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Check(Game.FindEntity('static_ai_1') = nil, 'a fresh spawn has no spawned entities');
    Check(Game.RestoreState(Saved), 'restore the saved game with spawned entities');
    Check(Game.FindEntity('static_ai_1') <> nil, 'the spawned AI is there again');
    if Game.FindEntity('static_ai_1') <> nil then
    begin
      Check(Map.FindModelEntity('static_ai_1') <> nil, 'built again (a model entity)');
      CheckEquals(Monsters, Game.Monsters.Count, 'the same monsters');
      if Map.FindModelEntity('static_ai_1') <> nil then
        CheckNear(460, CgeToD3(Map.FindModelEntity('static_ai_1').Holder.Translation).X, 'where it was', 1);
      Found := False;
      for Mon in Game.Monsters do
        if (Mon.Model.Entity.Name = 'static_ai_1') and (Mon.Actor <> nil) and Mon.NoDamage then
          Found := True;
      Check(Found, 'a monster with its AI script that still ignores damage');
    end;
    CheckEquals(Emitters, Game.EmitterEntities.Count, 'the spawned emitter is there again');
    Check(Map.FindBrush('static_spawned_1') <> nil, 'the spawned static model is there again');
    if Map.FindBrush('static_spawned_1') <> nil then
      CheckNear(460, CgeToD3(Map.FindBrush('static_spawned_1').Scene.Translation).X, 'where it was', 1);
    Game.Update(0.05, Eye);
    Game.Update(0.05, Eye);
    Check(True, 'the game runs on after the load');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ func_securitycamera, func_beam and trigger_flashlight in the test map. }
procedure TestCameraBeamFlashlight;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye, Before: TVector3;
  I: Integer;
  RemoveMe: TRemoveType;
  M: TD3MiscEntity;
  B: TD3BrushEntity;
  Yaw, CamFov: Single;
  App: TAppearanceNode;
  Health: Integer;
  CamRot: TMatrix3;
  CamFwd: TVector3;
  Proj: TD3Projectile;
  Along: Single;
  DodgeAway: TVector3;
  DodgeProj: TObject;
  DodgeWhat: String;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the camera, beam and flashlight trigger');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.NoTarget := False;
    Game.God := True;

    { the camera sweeps while nobody is in sight }
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    M := Game.MiscOf(Game.FindEntity('camera_1'));
    Check(M <> nil, 'camera_1 is a security camera');
    if M <> nil then
    begin
      Yaw := M.CamAngles.Y;
      Check(Game.SecurityCameraView(M.Entity, CamRot, CamFov), 'a security camera has a view');
      CamFwd := Vector3(CamRot.Data[0, 0], CamRot.Data[0, 1], CamRot.Data[0, 2]);
      for I := 1 to 10 do
        Game.Update(0.05, Eye);
      Check(Abs(M.CamAngles.Y - Yaw) > 5, 'the camera sweeps its yaw');
      { a monitor showing it follows the sweep (scanFov: 120) }
      Game.SecurityCameraView(M.Entity, CamRot, CamFov);
      Check(TVector3.DotProduct(CamFwd, Vector3(CamRot.Data[0, 0], CamRot.Data[0, 1], CamRot.Data[0, 2])) < 0.999,
        'the camera''s view turned with the sweep');
      CheckNear(120, CamFov, 'its view''s fov is its scanFov', 0.01);
      CheckEquals(0, M.CamAlert, 'nobody in sight: scanning');
      { the player in front of it, within scanDist }
      Eye := D3ToCge(Vector3(180, -100, 0)) + Vector3(0, PlayerEyeHeight, 0);
      for I := 1 to 4 do
        Game.Update(0.05, Eye);
      CheckEquals(2, M.CamAlert, 'it sees the player: alert');
      for I := 1 to 24 do
        Game.Update(0.05, Eye);
      CheckEquals(3, M.CamAlert, 'after sightTime it is activated (its targets fired)');
      CheckNear(3, M.Brush.Parms.Parms[7], 'shaderParm7 is the alert mode', 0.01);
      { shot to pieces: it stops }
      Game.DamageMisc(M, 1000, 'damage_test_hurt');
      Check(M.Dead, 'the camera is destroyed');
    end;

    { the beam: a quad from beam_1 to beam_1_end, tinted by its _color,
      shown and hidden by activation }
    B := Map.FindBrush('beam_1');
    Check(B <> nil, 'beam_1 is built');
    Check(Map.FindBrush('beam_1_end') <> nil, 'its end is an entity scripts can move');
    if B <> nil then
    begin
      Map.UpdateVisibility(nil);
      Check(B.Scene.Exists, 'the beam is on');
      Before := B.Scene.BoundingBox.Size;
      CheckNear(110, Before.Z, 'it reaches its target (110 units along y)', 6);
      Game.Activate(B.Entity);
      Check(not B.Scene.Exists, 'activation hides it');
      Game.Activate(B.Entity);
      Check(B.Scene.Exists, 'and shows it again');
    end;

    { the flashlight's beam fires trigger_flashlight_1; walking into it doesn't }
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.SetFlashlightBeam(False, TVector3.Zero);
    for I := 1 to 3 do
      Game.Update(0.05, Eye);
    Check(not Game.TriggerFired('trigger_flashlight_1'), 'the flashlight is off: not fired');
    Game.SetFlashlightBeam(True, D3ToCge(Vector3(-230, -230, 150)) - Eye);
    Game.Update(0.05, Eye);
    Check(Game.TriggerFired('trigger_flashlight_1'), 'the flashlight''s beam fires it');

    { d3xp's portal sky: the material's sort, the depth-only appearance,
      the active info_portalsky }
    Check(Decls.Material('textures/test/portal_sky').PortalSky, 'sort portalSky is read');
    Check(not Decls.Material('textures/test/flare').PortalSky, 'other materials are no portal sky');
    App := PortalSkyAppearance;
    try
      Check((App.DepthMode <> nil) and not App.DepthMode.ColorWrite,
        'portal sky surfaces write only the depth (DepthMode.colorWrite)');
    finally
      FreeAndNil(App);
    end;
    Check(not Map.HasPortalSky, 'no surface shows the portal sky in the test map');
    Check((Game.PortalSky <> nil) and (Game.PortalSky.Name = 'info_portalsky_1'),
      'the portal sky without "triggered" is active from the start');
    Game.Activate(Game.FindEntity('info_portalsky_2'));

    { a static entity only script/doom_main.script names isn't merged (the
      merge read only maps/<map>.script; commoutside's goofyarm_4) }
    Check(Map.FindBrush('static_scripted_1') <> nil,
      'a func_static a script/ file names keeps its own scene');

    { god mode stops all damage but noGod's (kill volumes); a god mode
      route walk stops that too (BFG hell1's lava killed the route) }
    Game.God := True;
    Health := Game.Health;
    Game.RouteInvulnerable := True;
    Game.DamagePlayer(100, 'damage_test_lava', TVector3.Zero);
    CheckEquals(Health, Game.Health, 'a god mode route walk survives noGod damage');
    Game.RouteInvulnerable := False;
    Game.DamagePlayer(100, 'damage_test_lava', TVector3.Zero);
    Check(Game.Health < Health, 'noGod damage passes plain god mode');

    { the grabber catches a monster's projectile in front of the eye (it
      stays there, its fuse running) and throws it as the player's }
    Eye := D3ToCge(Vector3(0, -100, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Eye);
    Proj := Game.SpawnProjectile('projectile_test', 'blob_ranged_1',
      Eye + D3ToCge(Vector3(100, 0, 0)), D3ToCge(Vector3(-300, 0, 0)));
    Check(Proj <> nil, 'a monster''s projectile');
    if Proj <> nil then
    begin
      Along := 384;
      CheckEquals(1, Game.UpdateGrabberCatch(Vector3(1, 0, 0), CgeToD3(Eye), False, Along),
        'the grabber has it in reach');
      Along := 384;
      CheckEquals(2, Game.UpdateGrabberCatch(Vector3(1, 0, 0), CgeToD3(Eye), True, Along),
        'the grabber catches it');
      Check(Game.GrabbedProjectile = Proj, 'held');
      Game.Update(0.05, Eye);
      Check(Proj.Velocity.IsZero, 'it stays in the grabber');
      Game.ReleaseGrabberCatch(Vector3(1, 0, 0));
      Check(Proj.FromPlayer, 'thrown, it is the player''s');
      CheckNear(1000, Proj.Velocity.Length, 'thrown at 1000 (THROW_SCALE)', 1);
      Check(TVector3.DotProduct(Proj.Velocity, D3ToCge(Vector3(1, 0, 0))) > 990, 'along the view');
    end;

    { the fighting bot's dodge: a monster's ball on its way to the eye, the
      way out sideways; none when it flies past or away }
    Proj := Game.SpawnProjectile('projectile_test', 'blob_ranged_1',
      Eye + D3ToCge(Vector3(150, 10, 0)), D3ToCge(Vector3(-300, 0, 0)));
    Check(Proj <> nil, 'a ball thrown at the player');
    if Proj <> nil then
    begin
      Check(Game.IncomingProjectile(Eye, 40, 0.7, 1000, DodgeAway, DodgeProj, DodgeWhat), 'a ball on its way');
      Check(DodgeProj = Proj, 'that ball');
      CheckEquals('projectile_test', DodgeWhat, 'its def');
      CheckNear(1, DodgeAway.Length, 'a way out', 0.001);
      CheckNear(0, DodgeAway.Y, 'sideways, not up', 0.001);
      Check(TVector3.DotProduct(CgeToD3(Eye + DodgeAway) - CgeToD3(Eye), Vector3(0, -1, 0)) > 0.9,
        'away from the side it passes (it passes 10 to the left: out to the right)');
      Proj.Velocity := D3ToCge(Vector3(300, 0, 0));
      Check(not Game.IncomingProjectile(Eye, 40, 0.7, 1000, DodgeAway, DodgeProj, DodgeWhat), 'none flying away');
      Proj.Velocity := D3ToCge(Vector3(-30, 0, 0));
      Check(not Game.IncomingProjectile(Eye, 40, 0.7, 1000, DodgeAway, DodgeProj, DodgeWhat), 'none 5 s away');
      Proj.Position := Eye + D3ToCge(Vector3(150, 100, 0));
      Proj.Velocity := D3ToCge(Vector3(-300, 0, 0));
      Check(not Game.IncomingProjectile(Eye, 40, 0.7, 1000, DodgeAway, DodgeProj, DodgeWhat), 'none passing 100 away');
      Proj.Position := Eye + D3ToCge(Vector3(1000, 10, 0));
      Proj.Velocity := D3ToCge(Vector3(-2000, 0, 0));
      Check(not Game.IncomingProjectile(Eye, 40, 0.7, 1000, DodgeAway, DodgeProj, DodgeWhat), 'none as fast as a bullet');
      Check(Game.IncomingProjectile(Eye, 40, 0.7, 3000, DodgeAway, DodgeProj, DodgeWhat), 'unless faster ones count');
    end;

    { armor saves ceil(damage * 0.3f) in float (idPlayer::CalcDamagePoints),
      at most what is left, and leaves at least 1 }
    CheckEquals(3, TD3Game.ArmorSaves(8, 100, False), 'armor saves 3 of 8');
    CheckEquals(3, TD3Game.ArmorSaves(10, 100, False), 'armor saves 3 of 10 (float)');
    CheckEquals(9, TD3Game.ArmorSaves(30, 100, False), 'armor saves 9 of 30');
    CheckEquals(2, TD3Game.ArmorSaves(30, 2, False), 'armor saves what is left');
    CheckEquals(0, TD3Game.ArmorSaves(1, 100, False), 'a hit of 1 goes through armor');
    CheckEquals(0, TD3Game.ArmorSaves(30, 100, True), 'noArmor damage');

    { an md5 model's shader parameters: script events set them, its head
      too (setShaderParm( 4, -sys.getTime() ) starts a fade) }
    Game.SetEntityParm(Game.FindEntity('blob_1'), 4, -2.5);
    Check((Map.FindModelEntity('blob_1') <> nil) and
      (Abs(Map.FindModelEntity('blob_1').Instance.Parms.Parms[4] + 2.5) < 0.001),
      'setShaderParm on an md5 model sets its parm4');
    Check(Game.EntityParms(Game.FindEntity('blob_1')) = Map.FindModelEntity('blob_1').Instance.Parms,
      'an md5 model''s parameters are its instance''s');
    Check((Game.PortalSky <> nil) and (Game.PortalSky.Name = 'info_portalsky_2'),
      'activating the other one makes it the portal sky');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ The fighting playthrough's choices: its target and its weapon. }
procedure TestFight;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye, Target: TVector3;
  TargetName, First: String;
  I: Integer;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the fight');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.God := True;
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.NoTarget := True;
    Game.Update(0.05, Eye);
    Check(not Game.FightTarget(Eye, 1200, '', Target, TargetName), 'nothing is after the player yet');
    CheckEquals(1, Game.BestFightSlot, 'the pistol is the best weapon at the start');
    Game.Give('weapon', 'weapon_test_shotgun');
    Game.Clip[2] := 0;
    CheckEquals(1, Game.BestFightSlot, 'a shotgun without shells isn''t chosen');
    Game.Clip[2] := 4;
    CheckEquals(2, Game.BestFightSlot, 'a loaded shotgun is');
    { blob_ranged_1 attacks once activated }
    Game.NoTarget := False;
    Game.Activate(Game.FindEntity('blob_ranged_1'));
    for I := 1 to 40 do
      Game.Update(0.05, Eye);
    Check(Game.FightTarget(Eye, 1200, '', Target, TargetName), 'a monster is after the player');
    Check(TargetName <> '', 'the target has a name');
    Check(PointsDistance(Target, Eye) < 1200, 'the target is in range');
    Check(not Game.FightTarget(Eye, 10, '', Target, TargetName), 'no target out of range');
    First := TargetName;
    Check(not Game.FightTarget(Eye, 1200, 'x,' + First, Target, TargetName) or (TargetName <> First),
      'an ignored monster is left out');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ Saved games: the state of one game put onto a freshly spawned one. }
procedure TestSaveLoad;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Far: TVector3;
  Saved, Carried: String;
  I, J, Threads: Integer;
  SavedTime: Single;
  T: TD3MiscEntity;
begin
  Saved := '';
  Threads := 0;
  SavedTime := 0;
  for I := 0 to 1 do
  begin
    World := TCastleRootTransform.Create(nil);
    Map := TDoom3Map.Create(World);
    World.Add(Map);
    Game := nil;
    try
      Check(Map.LoadMap('testmap'), 'load testmap for a saved game');
      Game := TD3Game.Create(Map);
      Game.Health := 100;
      Game.Armor := 0;
      Game.Spawn;
      Game.NoTarget := True;
      Far := D3ToCge(Vector3(-200, -100, 0)) + Vector3(0, PlayerEyeHeight, 0);
      Game.Update(0.05, Far);
      if I = 0 then
      begin
        { the first game: hurt, armored, an item taken, a light switched,
          a barrel exploded, a clearance }
        Game.Health := 61;
        Game.Give('armor', '35');
        Game.Update(0.05, D3ToCge(Vector3(0, -210, 0)) + Vector3(0, PlayerEyeHeight, 0));
        Game.Update(0.05, D3ToCge(Vector3(0, -210, 0)) + Vector3(0, PlayerEyeHeight, 0));
        Check(Game.ItemOf(Game.FindEntity('item_armor_1')).PickedUp, 'the armor was picked up before saving');
        { (the trigger walked into below switches light_trig on) }
        Game.Activate(Game.FindEntity('security_1'));
        T := Game.MiscOf(Game.FindEntity('barrel_exp_1'));
        Game.DamageMiscAt(T.Brush.Scene.BoundingBox.Center, 50, 'damage_test_hurt');
        Game.Update(0.05, Far);
        { the trigger's script function ran, the map's script waits }
        for J := 1 to 30 do
          Game.Update(0.05, D3ToCge(Vector3(330, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
        CheckNear(1, Game.Script.GlobalValue('trigger_calls').F, 'the trigger''s script function ran before saving');
        { a light's color, a projectile in flight, a monster's body, god }
        Map.SetLightParm(Map.FindLight('light_1'), 0, 0.25);
        Game.SpawnProjectile('projectile_test', 'blob_1', D3ToCge(Vector3(-100, -100, 60)), D3ToCge(Vector3(0, 1, 0)));
        { a plain kill (blob_1 has 80 health) and a gib: past -20 by a
          gibbing damage def, like idActor::Damage; a gibbing def that only
          kills doesn't gib, nor does a big hit of a def without "gib" }
        Game.DamageMonster(Game.Monsters[0], 90, 'damage_test_gib', Vector3(1, 0, 0));
        Check(not Game.Monsters[0].Gibbed, 'a plain kill doesn''t gib, even by a gibbing def');
        Game.DamageMonster(Game.Monsters[1], 1000, 'damage_test_gib', Vector3(1, 0, 0));
        Check(Game.Monsters[1].Gibbed, 'a big hit gibs');
        Game.God := True;
        Game.Update(0.05, D3ToCge(Vector3(330, 0, 0)) + Vector3(0, PlayerEyeHeight, 0));
        Check(Game.Projectiles.Count > 0, 'a projectile flies before saving');
        Game.Give('weapon', 'weapon_test_shotgun');
        Carried := Game.PersistentInfo;
        Threads := Game.Script.ThreadCount;
        SavedTime := Game.Time;
        Saved := Game.SaveState('testmap');
        CheckEquals('testmap', TD3Game.SavedMapName(Saved), 'the saved game names its map');
        CheckEquals('', TD3Game.SavedMapName('something else'), 'other text is not a saved game');
        Check(not Game.RestoreState('something else'), 'other text is not restored');
      end else
      begin
        Check(not Game.ItemOf(Game.FindEntity('item_armor_1')).PickedUp, 'a fresh game has the armor');
        { what the level's end takes to the next map (Doom 3's persistent
          info): the weapons and the armor }
        Check(not Game.HasWeapon(2), 'a fresh game has no shotgun');
        Game.RestorePersistentInfo(Carried);
        Check(Game.HasWeapon(2), 'the shotgun carried to the next map');
        Check(Game.Armor >= 35, 'the armor carried to the next map');
        { as if the monster were hidden at spawn (shown by a trigger in
          the saved game): its body must come back as a ragdoll all the
          same (Mars City Underground's imps sank away after a load) }
        Game.Monsters[0].Model.Hidden := True;
        Game.Monsters[0].Model.Holder.Exists := False;
        Check(Game.RestoreState(Saved), 'restore the saved game');
        CheckEquals(61, Game.Health, 'restored health');
        Check(Game.Armor > 35, 'restored armor (the pickup''s and the given)');
        Check(Game.ItemOf(Game.FindEntity('item_armor_1')).PickedUp, 'the armor stays picked up');
        Check(Map.Light(Map.FindLight('light_trig')).StartOn, 'the light the trigger switched on stays on');
        CheckEquals('Test Access', Game.Security, 'the clearance');
        T := Game.MiscOf(Game.FindEntity('barrel_exp_1'));
        Check(T.Dead and T.Brush.Hidden, 'the barrel stays exploded');
        Check(not Game.MiscOf(Game.FindEntity('glass_1')).Dead, 'the pane is whole');
        CheckNear(0.25, Map.Light(Map.FindLight('light_1')).Parms.Parms[0], 'the light''s color', 0.001);
        Check(Game.Projectiles.Count > 0, 'the projectile flies again');
        Check(Game.God, 'god mode');
        Check(Game.Monsters[0].State = msDead, 'the monster stays dead');
        Check(Game.Monsters[0].Model.Holder.Exists and (Game.Monsters[0].Ragdoll <> nil), 'its body lies there as a ragdoll');
        Check(not Game.Monsters[0].Model.Hidden, 'its body is shown (hidden at spawn, shown in the save)');
        Check(Game.Monsters[1].State = msDead, 'the gibbed monster stays dead');
        Check(Game.Monsters[1].Gibbed and not Game.Monsters[1].Model.Holder.Exists and
          (Game.Monsters[1].Ragdoll = nil), 'the gibbed body stays gone (no ragdoll)');
        { the corpse takes damage on (idActor::Damage): from -10, 5 more
          leaves it at -15, 10 more past -20 by a gibbing def gibs it }
        Game.Monsters[0].Health := -10;
        Game.DamageMonster(Game.Monsters[0], 5, 'damage_test_gib', Vector3(1, 0, 0));
        Check(not Game.Monsters[0].Gibbed, 'a corpse not yet past -20 isn''t gibbed');
        Game.DamageMonster(Game.Monsters[0], 10, 'damage_test_gib', Vector3(1, 0, 0));
        Check(Game.Monsters[0].Gibbed, 'a corpse taken past -20 by a gibbing def gibs');
        { the script goes on: its variables, threads and clock }
        CheckNear(1, Game.Script.GlobalValue('trigger_calls').F, 'the script''s variable');
        CheckEquals(Threads, Game.Script.ThreadCount, 'the script''s threads');
        CheckNear(SavedTime, Game.Time, 'the game''s clock', 0.001);
        for J := 1 to 20 do
          Game.Update(0.05, Far);
        CheckNear(1, Game.Script.GlobalValue('trigger_calls').F, 'the restored threads run on without starting over');
        Check(Game.Script.ThreadCount > 0, 'threads still run');
      end;
    finally
      FreeAndNil(Game);
      FreeAndNil(World);
    end;
  end;
end;

{ Doom 3's dormancy (idEntity::DoDormantTests): a monster behind the
  closed door is dormant 3 s after it was cut off, not at once; seen once
  it is awake. }
procedure TestDormancyConnected;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Eye: TVector3;
  Mon, M: TD3Monster;
  RemoveMe: TRemoveType;
  Saved: String;

  procedure Step(const Seconds: Single);
  var
    I: Integer;
  begin
    for I := 1 to Round(Seconds / 0.1) do
    begin
      Game.Update(0.1, Eye);
      RemoveMe := rtNone;
      Map.Update(0.1, RemoveMe);
    end;
  end;

begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for dormancy');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Game.God := True;
    Game.NoTarget := True;
    Check(Game.DormantConnected, 'Doom 3''s dormancy rule by default');
    Mon := nil;
    for M in Game.Monsters do
      if M.Model.Entity.Name = 'blob_ranged_1' then
        Mon := M;
    Check(Mon <> nil, 'blob_ranged_1 in room B');
    if Mon = nil then
      Exit;
    { the player in room A's south-west corner, the door shut: cut off
      at the map's start, dormant 0.1 s later (idEntity::Spawn), after
      at least 6 frames (Doom 3's 6 tics: its script starts its idle) }
    Eye := D3ToCge(Vector3(-160, -160, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.5);
    Check(not Mon.Model.Dormant, 'cut off at the start: thinks its first 6 frames');
    Step(0.2);
    Check(Mon.Model.Dormant, 'cut off at the start: dormant within 0.1 s');
    { activated: 3 s more before it is dormant again (idAI::Activate) }
    Game.Activate(Game.FindEntity('blob_ranged_1'));
    Step(1);
    Check(not Mon.Model.Dormant, 'activated: not dormant at once');
    Step(2.5);
    Check(Mon.Model.Dormant, 'cut off for 3 s: dormant');
    { in room B: connected and in the PVS, awake }
    Eye := D3ToCge(Vector3(420, -250, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Step(0.5);
    Check(not Mon.Model.Dormant and Mon.Model.Awakened, 'seen: awake');
    { a saved game keeps it (fl.hasAwakened): the load spawns it anew }
    Saved := Game.SaveState('testmap');
    Check(Pos('dormancy'#9'blob_ranged_1'#9'1', Saved) > 0, 'the saved game has its dormancy');
    FreeAndNil(Game);
    Check(Map.LoadMap('testmap'), 'load testmap again for its dormancy');
    Game := TD3Game.Create(Map);
    Game.Spawn;
    Check(Game.RestoreState(Saved), 'restore the saved game');
    Mon := nil;
    for M in Game.Monsters do
      if M.Model.Entity.Name = 'blob_ranged_1' then
        Mon := M;
    Check((Mon <> nil) and Mon.Model.Awakened, 'restored: awake once');
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ A monster without a ragdoll sinks into the floor and disappears;
  it must stop sinking then (corpses ended 22000 units down). }
procedure TestDeadMonsterSinkStops;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Far: TVector3;
  Mon: TD3Monster;
  StartY: Single;
  I: Integer;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := nil;
  try
    Check(Map.LoadMap('testmap'), 'load testmap for a sinking corpse');
    Game := TD3Game.Create(Map);
    Game.DormantConnected := False;
    Game.RagdollEnabled := False;
    Game.Health := 100;
    Game.Spawn;
    Game.NoTarget := True;
    Far := D3ToCge(Vector3(-200, -100, 0)) + Vector3(0, PlayerEyeHeight, 0);
    Game.Update(0.05, Far);
    Mon := Game.Monsters[0];
    StartY := Mon.Model.Holder.Translation.Y;
    Game.DamageMonster(Mon, 90, '', Vector3(1, 0, 0));
    Check(Mon.State = msDead, 'the monster died');
    for I := 1 to 200 do
      Game.Update(0.05, Far);
    Check(not Mon.Model.Holder.Exists, 'the sunk corpse is gone');
    Check(Mon.Model.Holder.Translation.Y > StartY - 100,
      Format('the corpse stopped sinking (%.0f below its floor after 10 s)',
        [StartY - Mon.Model.Holder.Translation.Y]));
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{ X-ray windows (xrayRenderMap) and spectrums: the stage and "spectrum"
  parsed, the map's window surface, the x-ray copy of the entity with a
  skin_xray (posed and placed like its owner), the spectrum's light left
  out. The view itself (a render) is checked by screenshots. }
procedure TestXray;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  M: TD3Material;
  ME, Owner: TD3ModelEntity;
  Ctx: TD3ExprContext;
begin
  M := Decls.Material('textures/test/xray_window');
  Check(M.HasXray, 'xrayRenderMap stage parsed');
  CheckEquals(256, M.XrayWidth, 'x-ray render width');
  CheckEquals(256, M.XrayHeight, 'x-ray render height');
  Check(M.XrayBlend = bmBlend, 'the x-ray stage blends');
  Check(M.DrawAsGlass, 'a material of only an x-ray stage is drawn by GlassAppearance');
  Check(not M.HasMirror, 'an x-ray stage is no mirror');
  Ctx := DefaultExprContext;
  Check((M.XrayColorExpr[0] <> nil) and (M.XrayColorExpr[1] <> nil), 'the x-ray stage''s color parsed');
  if (M.XrayColorExpr[0] <> nil) and (M.XrayColorExpr[1] <> nil) then
  begin
    CheckNear(0, M.XrayColorExpr[0].Eval(Ctx), 'x-ray stage red');
    CheckNear(1, M.XrayColorExpr[1].Eval(Ctx), 'x-ray stage green');
  end;
  CheckEquals(21, Decls.Material('models/test/blob_xray').Spectrum, 'spectrum of a surface material');
  CheckEquals(21, Decls.Material('lights/test_spectrum').Spectrum, 'spectrum of a light shader');
  CheckEquals(0, Decls.Material('textures/test/mirror').Spectrum, 'no spectrum by default');
  Check(not Decls.Material('textures/test/mirror').HasXray, 'a mirror is no x-ray window');

  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  try
    Check(Map.LoadMap('testmap'), 'load testmap for the x-ray window');
    CheckEquals(1, XraySurfaceCount, 'one x-ray window surface');
    CheckEquals(1, Map.XrayCopyCount, 'one entity with an x-ray skin');
    CheckEquals(-1, Map.FindLight('light_xray'), 'a light of a spectrum lights nothing here');
    Check(Map.FindLight('light_5') >= 0, 'other lights are there');
    Owner := nil;
    for ME in Map.Models do
      if ME.Entity.Name = 'xray_blob_1' then
        Owner := ME;
    Check(Owner <> nil, 'xray_blob_1 is a model entity');
    CheckEquals(2, Map.XrayRoot.Count, 'the spectrum''s light and the copy are in the x-ray world');
    Check(Map.XrayRoot[0] is TCastlePointLight, 'the x-ray view''s light (the map''s light of a spectrum)');
    Check(not Map.XrayRoot[1].Exists, 'the copy is not shown before the first update');
    CheckEquals(1, Map.UpdateXrayCopies, 'the copy shows with its owner');
    Check(Map.XrayRoot[1].Exists, 'the copy exists');
    if Owner <> nil then
    begin
      CheckVectorNear(Owner.Holder.Translation, Map.XrayRoot[1].Translation, 'the copy is at its owner''s place');
      Check(Map.XrayRoot[1].Parent <> Owner.Holder.Parent, 'the copy is not in the map''s world');
      Owner.Holder.Translation := Owner.Holder.Translation + Vector3(10, 0, 0);
      Map.UpdateXrayCopies;
      CheckVectorNear(Owner.Holder.Translation, Map.XrayRoot[1].Translation, 'the copy follows its owner');
      Owner.Holder.Exists := False;
      CheckEquals(0, Map.UpdateXrayCopies, 'the copy of an owner that is gone is not shown');
      Check(not Map.XrayRoot[1].Exists, 'the copy of an owner that is gone is not shown');
      { hidden until a trigger shows it: its x-ray copy shows all the same }
      Owner.Hidden := True;
      CheckEquals(1, Map.UpdateXrayCopies, 'a hidden owner''s copy shows (like Doom 3)');
    end;
    { the stages' textures: one size and one URL (one GL texture, which
      the game renders the x-ray view into) }
    Check(XrayTexture(0).IsTextureImage, 'the window''s texture has an image');
    if XrayTexture(0).IsTextureImage then
      CheckEquals(XrayTextureSize, XrayTexture(0).TextureImage.Width, 'the x-ray texture''s size');
    SetXrayScale(0.75);
    Check(True, 'the frustum''s scale set');
    { another load makes the window and the copy again, once }
    Check(Map.LoadMap('testmap'), 'load testmap again');
    CheckEquals(1, XraySurfaceCount, 'one x-ray window surface after a second load');
    CheckEquals(1, Map.XrayCopyCount, 'one x-ray copy after a second load');
    CheckEquals(2, Map.XrayRoot.Count, 'the old light and copy left the x-ray world');
  finally
    FreeAndNil(World);
  end;
  CheckEquals(0, XraySurfaceCount, 'the windows are forgotten with their map');
end;

{ Loading a map again and again (a saved game's load does it) must not
  grow the heap: what a load makes, the next one frees. }
procedure TestReloadMemory;
var
  World: TCastleRootTransform;
  Map: TDoom3Map;
  Game: TD3Game;
  Far: TVector3;
  I, J: Integer;
  RemoveMe: TRemoveType;
  Used: array [0..5] of PtrUInt;
begin
  World := TCastleRootTransform.Create(nil);
  Map := TDoom3Map.Create(World);
  World.Add(Map);
  Game := TD3Game.Create(Map);
  try
    Far := D3ToCge(Vector3(-200, -100, 0)) + Vector3(0, PlayerEyeHeight, 0);
    for I := 0 to High(Used) do
    begin
      Game.Clear;
      Check(Map.LoadMap('testmap'), 'load testmap again');
      Game.Health := 100;
      Game.Armor := 0;
      Game.Spawn;
      for J := 1 to 40 do
      begin
        RemoveMe := rtNone;
        Game.Update(0.05, Far);
        Map.Update(0.05, RemoveMe);
      end;
      Used[I] := GetFPCHeapStatus.CurrHeapUsed;
      Writeln(Format('  reload %d: heap %.2f MB', [I, Used[I] / (1024 * 1024)]));
    end;
    { the first loads fill caches (decls, images, models) }
    Check(Used[5] < Used[2] + 512 * 1024,
      Format('3 more loads grew the heap by %.2f MB', [(Used[5] - Used[2]) / (1024 * 1024)]));
  finally
    FreeAndNil(Game);
    FreeAndNil(World);
  end;
end;

{$I test_bfg.inc}
{$I test_swf.inc}
{$I test_installs.inc}
{$I test_settings.inc}
{$I test_lookparity.inc}
{$I test_playerphysics.inc}

begin
  if GetEnvironmentVariable('CD3_ROQ_DUMP') <> '' then
  begin
    DumpRoq(GetEnvironmentVariable('CD3_ROQ_DUMP'));
    Exit;
  end;
  InitializeLog;
  D3Fs.RegisterProtocol;
  RegisterImageProtocol;
  if not D3Fs.AddPk4('../data/base/castle_doom3_test.pk4') then
  begin
    Writeln('Cannot open ../data/base/castle_doom3_test.pk4 (run from tests/)');
    Halt(2);
  end;
  Decls.LoadAll;
  TestLexer;
  TestFiles;
  TestInflate;
  TestVorbis;
  TestDecls;
  TestStringsAndSoundFiles;
  TestGuiLists;
  TestGuiNesting;
  TestGuiClipping;
  TestRoq;
  TestBink;
  TestTorsoChannel;
  TestTorsoFrameCommands;
  TestAnimBlend;
  TestSyncedAnims;
  TestGuiTrigger;
  TestGuiWidgets;
  TestGuiTransforms;
  TestMenuGui;
  TestHudGui;
  TestRemoteViews;
  TestImages;
  TestProc;
  TestMapFile;
  TestMd5;
  TestJointMods;
  TestTrianglesClosed;
  TestStaticModels;
  TestMayaModels;
  TestEntityRotation;
  TestCollisionModel;
  TestPortals;
  TestOutsideAllAreas;
  TestExpressions;
  TestLightVolumes;
  TestSharedLightEffects;
  TestLightAtlas;
  TestMaterialStages;
  TestGuis;
  TestShadowCasters;
  TestShadowLights;
  TestDebugDraw;
  TestTriggers;
  TestEfx;
  TestMovers;
  TestBobbingAndPendulum;
  TestElevator;
  TestBindToJoint;
  TestMoveablePush;
  TestMiscEntities;
  TestMoverCrush;
  TestTriggerShapes;
  TestAttachments;
  TestBindAnchorsAndD3xpEvents;
  TestWoundSurfaceTypes;
  TestSmokeParticleSystems;
  TestHitLocations;
  TestSoundShakesAndPaths;
  TestBurnAway;
  TestWeaponTargets;
  TestLightBinding;
  TestMoveableItems;
  TestScriptVM;
  TestMapScripts;
  TestCinematics;
  TestActors;
  TestScriptedMonster;
  TestProjectiles;
  TestSplashDamage;
  TestRangedAttacks;
  TestFlying;
  TestDodgesAndCombatNodes;
  TestFlyingRouteAndThrows;
  TestCharacterAnimMove;
  TestItems;
  TestWeapons;
  TestWeaponPresentation;
  TestPlayerMotion;
  TestDamageFeedback;
  TestScriptSpawn;
  TestCameraBeamFlashlight;
  TestFight;
  TestSaveLoad;
  TestDeadMonsterSinkStops;
  TestDormancyConnected;
  TestXray;
  TestActivationsAndSpawns;
  TestReloadMemory;
  TestBfg;
  TestBfgCompressedDds;
  TestSwf;
  TestSwfNatives;
  TestSwfMenuSettings;
  TestInstallsAndDemoExtract;
  TestSettings;
  TestOpenMeshShadows;
  TestLightBoxes;
  TestReflectionMaskAndSky;
  TestNoclipDoorsAndPlayerDef;
  TestMoversAreasAndLights;
  TestFogLights;
  TestBurnStages;
  TestSurfaceParticles;
  TestFlaresAndLitStages;
  TestDropBackSides;
  TestDropModelBackSides;
  TestStaticModelNormals;
  TestNoSelfShadow;
  TestMd5MirroredMesh;
  TestGuiMaterialStages;
  TestGuiModelWindow;
  TestCrowdedSurfacesAndClosedLights;
  TestPowerups;
  TestMountedFlashlight;
  TestStaminaSkinsKnockback;
  TestPlayerPhysics;
  TestCrouchAndDeath;
  TestBrassAndRagdoll;
  TestArticulatedFigures;
  TestMonsterRagdoll;
  TestAas;
  TestAasChase;
  TestEnvProbes;
  TestParticles;
  TestParticleEntities;
  TestDamageEffects;
  TestExactStages;
  TestMirrorsDeformsDecals;
  TestGuiScripts;
  TestPlayerInfo;
  Writeln(Format('%d passed, %d failed', [Passed, Failed]));
  if Failed > 0 then
    Halt(1);
end.
