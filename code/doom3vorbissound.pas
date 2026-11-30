{
  Copyright 2026 Castle Doom 3 developers.

  This file is part of Castle Doom 3.

  Castle Doom 3 is free software; see the file LICENSE,
  included in this distribution, for details about the copyright.
}

{ The port's Ogg Vorbis decoder (Doom3Vorbis) as a sound format of Castle
  Game Engine: files named "<name>.ogg.d3ogg" (how D3SoundFile names an
  .ogg; the file system serves the .ogg's bytes for it) have the MIME type
  D3VorbisMime, read by a stream that decodes on demand. The engine reads
  it to its end for a sound loaded whole, and a part at a time, from a
  thread of the sound backend, for a streamed one (TCastleSound.Stream:
  music and long loops, see D3SoundStreamed), each playing source with a
  stream of its own. No Vorbis library is used. }
unit Doom3VorbisSound;

{$mode objfpc}{$H+}

interface

const
  D3VorbisExtension = '.d3ogg';
  D3VorbisMime = 'audio/x-castle-doom3-vorbis';
  { .ogg files of this size and more are played streamed (about 25 s of
    Doom 3's 22 kHz mono sounds; the 2004 game has 55 such files: music,
    long ambient loops, the PDA videos' sound) }
  D3StreamedSoundSize = 200 * 1024;

{ Register the format (once; GameInitialize and the tests call it). }
procedure RegisterD3Vorbis;

{ Should the sound file (as D3SoundFile names it) be played streamed? An
  Ogg Vorbis file of D3StreamedSoundSize or more, when the port's decoder
  reads it; env CD3_SOUND_STREAMING=0: never. }
function D3SoundStreamed(const SoundFile: String): Boolean;

implementation

uses
  SysUtils, Classes, Math,
  CastleUtils, CastleClassUtils, CastleUriUtils, CastleSoundBase, CastleInternalSoundFile, CastleTimeUtils,
  Doom3Vorbis, Doom3Files;

type
  { Decoded 16 bit samples of an Ogg Vorbis file, as far as they are read.
    Seeking goes only to the start (a loop, like the engine's own Vorbis
    stream). }
  TD3VorbisPcmStream = class(TStream)
  strict private
    FVorbis: TVorbisStream;
    { samples of a frame that didn't fit the last read }
    FRest: array of Byte;
    FRestCount: Integer;
  public
    constructor Create(const Source: TStream);
    destructor Destroy; override;
    function Read(var Buffer; Count: Longint): Longint; override;
    function Write(const Buffer; Count: Longint): Longint; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
    property Vorbis: TVorbisStream read FVorbis;
    class function ReadStream(const Url: String; const Stream: TStream;
      out SampleFormat: TSoundSampleFormat; out Channels: Cardinal; out Frequency: TSoundFrequency;
      out Duration: TFloatTime): TStream;
  end;

constructor TD3VorbisPcmStream.Create(const Source: TStream);
var
  Mem: TMemoryStream;
begin
  inherited Create;
  { the stream keeps its own copy of the file: the source is the caller's }
  Mem := TMemoryStream.Create;
  try
    Mem.CopyFrom(Source, Source.Size - Source.Position);
    FVorbis := TVorbisStream.Create(Mem.Memory, Mem.Size);
  finally
    Mem.Free;
  end;
end;

destructor TD3VorbisPcmStream.Destroy;
begin
  FreeAndNil(FVorbis);
  inherited Destroy;
end;

function TD3VorbisPcmStream.Read(var Buffer; Count: Longint): Longint;
var
  FrameSize, Frames, Got, Take: Integer;
  Dest: PByte;
begin
  Result := 0;
  Dest := @Buffer;
  FrameSize := FVorbis.Channels * 2;
  { what was left of the last frame }
  if FRestCount > 0 then
  begin
    Take := Min(FRestCount, Count);
    Move(FRest[0], Dest^, Take);
    if Take < FRestCount then
      Move(FRest[Take], FRest[0], FRestCount - Take);
    Dec(FRestCount, Take);
    Inc(Dest, Take);
    Inc(Result, Take);
    Dec(Count, Take);
  end;
  Frames := Count div FrameSize;
  if Frames > 0 then
  begin
    Got := FVorbis.Read(PSmallInt(Dest), Frames);
    Inc(Dest, Got * FrameSize);
    Inc(Result, Got * FrameSize);
    Dec(Count, Got * FrameSize);
    if Got < Frames then
      Exit; { the end }
  end;
  { a read that ends inside a frame: one more frame, its start given now }
  if (Count > 0) and (Count < FrameSize) then
  begin
    SetLength(FRest, FrameSize);
    if FVorbis.Read(PSmallInt(@FRest[0]), 1) = 1 then
    begin
      Move(FRest[0], Dest^, Count);
      FRestCount := FrameSize - Count;
      Move(FRest[Count], FRest[0], FRestCount);
      Inc(Result, Count);
    end;
  end;
end;

function TD3VorbisPcmStream.Write(const Buffer; Count: Longint): Longint;
begin
  raise EStreamError.Create('TD3VorbisPcmStream is read only');
  Result := 0;
end;

function TD3VorbisPcmStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  Result := 0;
  if (Origin = soCurrent) and (Offset = 0) then
    Exit;
  if (Origin = soBeginning) and (Offset = 0) then
  begin
    FVorbis.Rewind;
    FRestCount := 0;
    Exit;
  end;
  raise EStreamNotImplementedSeek.Create('TD3VorbisPcmStream.Seek goes only to the start');
end;

class function TD3VorbisPcmStream.ReadStream(const Url: String; const Stream: TStream;
  out SampleFormat: TSoundSampleFormat; out Channels: Cardinal; out Frequency: TSoundFrequency;
  out Duration: TFloatTime): TStream;
var
  S: TD3VorbisPcmStream;
begin
  try
    S := TD3VorbisPcmStream.Create(Stream);
  except
    on E: EDoom3Vorbis do
      raise ESoundFileError.CreateFmt('"%s": %s', [UriDisplay(Url), E.Message]);
  end;
  SampleFormat := sfPCM16;
  Channels := S.Vorbis.Channels;
  Frequency := S.Vorbis.Rate;
  if S.Vorbis.Rate > 0 then
    Duration := S.Vorbis.TotalSamples / S.Vorbis.Rate
  else
    Duration := 0;
  Result := S;
end;

var
  Registered: Boolean;

procedure RegisterD3Vorbis;
begin
  if Registered then
    Exit;
  Registered := True;
  UriMimeExtensions.AddOrSetValue(D3VorbisExtension, D3VorbisMime);
  RegisterSoundFormat(D3VorbisMime, @TD3VorbisPcmStream(nil).ReadStream);
end;

var
  StreamingState: Integer = -1;

function D3SoundStreamed(const SoundFile: String): Boolean;
begin
  if StreamingState < 0 then
    StreamingState := Ord(GetEnvironmentVariable('CD3_SOUND_STREAMING') <> '0');
  Result := (StreamingState <> 0) and SameText(ExtractFileExt(SoundFile), D3VorbisExtension) and
    (D3Fs.FileSize(SoundFile) >= D3StreamedSoundSize);
end;

end.
