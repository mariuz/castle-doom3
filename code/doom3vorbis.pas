{
  Copyright 2026 Castle Doom 3 developers.

  This file is part of Castle Doom 3.

  Castle Doom 3 is free software; see the file LICENSE,
  included in this distribution, for details about the copyright.
}

{ Ogg Vorbis decoder for Doom 3's sounds (its .ogg files), in Pascal: no
  libvorbis / libogg / vorbisfile libraries (without them no .ogg loaded
  and the game was mostly silent). TVorbisStream decodes on demand, a
  packet at a time (music and long loops are streamed: Doom3VorbisSound
  gives it to the engine's sound streaming); DecodeOggVorbis reads a whole
  file into 16 bit PCM, OggVorbisToWav makes a WAV file of it.

  Vorbis I (xiph.org's specification): the Ogg pages' packets of the first
  logical stream, the identification and setup headers (codebooks with
  lookup types 0, 1 and 2, floor type 1, residue types 0, 1 and 2, channel
  coupling, mappings, modes), and the audio packets (floor curves, residue,
  inverse coupling, the inverse MDCT as a DCT-IV through an FFT of a
  quarter of the block, windows and overlap-add). Floor type 0 (old
  encoders; no Doom 3 file has it) is refused. }
unit Doom3Vorbis;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

type
  EDoom3Vorbis = class(Exception);
  TVorbisPcm = array of SmallInt;

  { An Ogg Vorbis file being decoded: Read gives the next samples, as far
    as asked (only the packets needed are decoded: a few thousand samples
    are kept, whatever the file's length). Its own copy of the file's
    data; no shared state, so each stream can be read by a thread of its
    own. Create raises EDoom3Vorbis when the data isn't a Vorbis stream
    this decoder reads. }
  TVorbisStream = class
  strict private
    FData: array of Byte;
    FDecoder: TObject;
    FReader: Pointer;
    FChannels, FRate: Integer;
    FTotal, FEmitted: Int64;
    FEnded: Boolean;
    procedure Start;
  public
    constructor Create(const Data: PByte; const Size: PtrInt);
    destructor Destroy; override;
    property Channels: Integer read FChannels;
    property Rate: Integer read FRate;
    { The stream's samples a channel (the last Ogg page says), 0 when
      unknown. }
    property TotalSamples: Int64 read FTotal;
    { The next samples, interleaved 16 bit: up to Frames of every channel
      into Dest; how many it gave, 0 at the end. }
    function Read(const Dest: PSmallInt; const Frames: Integer): Integer;
    { Back to the start (a loop). }
    procedure Rewind;
  end;

{ Decode an Ogg Vorbis file in memory to interleaved 16 bit samples. Raises
  EDoom3Vorbis when the data isn't a Vorbis stream this decoder reads. }
procedure DecodeOggVorbis(const Data: PByte; const Size: PtrInt;
  out Channels, Rate: Integer; out Pcm: TVorbisPcm);

{ An Ogg Vorbis file as a 16 bit PCM WAV file in memory (the caller frees
  it); nil when it can't be decoded. }
function OggVorbisToWav(const Source: TStream): TMemoryStream;

implementation

uses
  Math;

{$R-}{$Q-}
{$pointermath on}

const
  FastBits = 10;
  FastSize = 1 shl FastBits;

type
  TSingleArray = array of Single;
  TIntArray = array of Integer;

  { A codebook: the Huffman code of its entries (Fast: the next FastBits
    bits to entry and length, 0 for longer codes, which walk Tree: pairs of
    children, negative ones are -(entry + 1)), and its vectors (Dims
    values an entry). }
  TCodebook = record
    Dims, Entries: Integer;
    Lengths: array of Byte;
    Fast: array of Integer;
    Tree: array of Integer;
    TreeCount: Integer;
    LookupType: Integer;
    Vectors: TSingleArray;
  end;
  PCodebook = ^TCodebook;

  TFloor1 = record
    Partitions: Integer;
    PartitionClass: array [0..31] of Integer;
    ClassDims, ClassSubs, ClassMaster: array [0..15] of Integer;
    SubclassBooks: array [0..15, 0..7] of Integer;
    Multiplier, Values: Integer;
    X: array [0..64] of Integer;
    { the points in the order of their X, and each point's neighbors
      among the ones before it }
    Sorted, Low, High: array [0..64] of Integer;
  end;

  TResidue = record
    Kind, First, Last, PartitionSize, Classifications, ClassBook: Integer;
    Books: array [0..63, 0..7] of Integer;
  end;

  TMapping = record
    Submaps, CouplingSteps: Integer;
    Magnitude, Angle: array [0..255] of Integer;
    Mux: array [0..255] of Integer;
    SubmapFloor, SubmapResidue: array [0..15] of Integer;
  end;

  TMode = record
    BlockFlag: Boolean;
    Mapping: Integer;
  end;

  TComplex = record
    Re, Im: Single;
  end;

  { The tables of the inverse MDCT of one block size (N samples a block,
    N / 2 coefficients): the twiddles and the FFT's (N / 4 points). }
  TMdct = record
    N: Integer;
    Twiddle: array of TComplex;
    FftCos, FftSin: TSingleArray;
    Reverse: TIntArray;
    Work: array of TComplex;
    Dct: TSingleArray;
  end;

  TDecoder = class
  public
    { the packet being read }
    Data: PByte;
    DataSize, BitPos: PtrInt;
    Eop: Boolean;

    Channels, Rate: Integer;
    BlockSize: array [0..1] of Integer;
    Books: array of TCodebook;
    Floors: array of TFloor1;
    Residues: array of TResidue;
    Mappings: array of TMapping;
    Modes: array of TMode;
    Mdct: array [0..1] of TMdct;
    Windows: array [0..1] of TSingleArray;
    InverseDb: array [0..255] of Single;

    { the decoded samples of each channel, from the middle of the first
      block; the middle of the last block decoded }
    Output: array of TSingleArray;
    OutputCount: PtrInt;
    HasBlock: Boolean;
    PrevSize: Integer;
    Center: PtrInt;
    { how far Output is written (the samples past OutputCount wait for
      the next block) }
    Filled: PtrInt;
    { The first Count samples were taken: the rest moves to the front. }
    procedure Consume(const Count: PtrInt);
    { Before the first audio packet again. }
    procedure ResetOutput;

    function Bits(const N: Integer): Cardinal;
    function Bit: Cardinal;
    procedure StartPacket(const AData: PByte; const ASize: PtrInt);
    function DecodeScalar(const Book: PCodebook): Integer;
    procedure ReadIdentification;
    procedure ReadSetup;
    procedure ReadCodebook(var Book: TCodebook);
    procedure BuildHuffman(var Book: TCodebook);
    procedure InitMdct(var M: TMdct; const N: Integer);
    procedure InverseMdct(var M: TMdct; const Spectrum: PSingle; const Dest: PSingle);
    procedure DecodeAudio;
    function DecodeFloor(const F: TFloor1; const N2: Integer; const Curve: PSingle): Boolean;
    procedure DecodeResidue(const R: TResidue; const Vectors: array of PSingle;
      const Skip: array of Boolean; const Count, N2: Integer);
  end;

procedure Fail(const Msg: String);
begin
  raise EDoom3Vorbis.Create('Vorbis: ' + Msg);
end;

function ILog(const V: Cardinal): Integer;
var
  X: Cardinal;
begin
  Result := 0;
  X := V;
  while X <> 0 do
  begin
    Inc(Result);
    X := X shr 1;
  end;
end;

{ TDecoder: the bits of a packet, from the low bit of each byte }

procedure TDecoder.StartPacket(const AData: PByte; const ASize: PtrInt);
begin
  Data := AData;
  DataSize := ASize;
  BitPos := 0;
  Eop := False;
end;

function TDecoder.Bits(const N: Integer): Cardinal;
var
  BytePos: PtrInt;
  V: QWord;
  I, Have: Integer;
begin
  if N = 0 then
    Exit(0);
  BytePos := BitPos shr 3;
  if BitPos + N > DataSize * 8 then
  begin
    { past the packet's end: zeros (the packet's decode ends there) }
    Eop := True;
    BitPos := DataSize * 8;
    Exit(0);
  end;
  if BytePos + 8 <= DataSize then
    V := PQWord(Data + BytePos)^
  else
  begin
    V := 0;
    Have := DataSize - BytePos;
    for I := 0 to Have - 1 do
      V := V or (QWord(Data[BytePos + I]) shl (8 * I));
  end;
  Result := Cardinal((V shr (BitPos and 7)) and ((QWord(1) shl N) - 1));
  Inc(BitPos, N);
end;

function TDecoder.Bit: Cardinal;
begin
  if BitPos >= DataSize * 8 then
  begin
    Eop := True;
    Exit(0);
  end;
  Result := (Data[BitPos shr 3] shr (BitPos and 7)) and 1;
  Inc(BitPos);
end;

function TDecoder.DecodeScalar(const Book: PCodebook): Integer;
var
  BytePos: PtrInt;
  V: QWord;
  Entry, Node, I, Have: Integer;
begin
  { the next bits without taking them (zeros past the end) }
  BytePos := BitPos shr 3;
  if BytePos + 8 <= DataSize then
    V := PQWord(Data + BytePos)^ shr (BitPos and 7)
  else
  begin
    V := 0;
    Have := DataSize - BytePos;
    for I := 0 to Have - 1 do
      V := V or (QWord(Data[BytePos + I]) shl (8 * I));
    V := V shr (BitPos and 7);
  end;
  Entry := Book^.Fast[Cardinal(V) and (FastSize - 1)];
  if Entry <> 0 then
  begin
    Inc(BitPos, Entry and 31);
    if BitPos > DataSize * 8 then
    begin
      Eop := True;
      BitPos := DataSize * 8;
      Exit(-1);
    end;
    Exit(Entry shr 5);
  end;
  { a longer code: down the tree, a bit at a time }
  if Book^.TreeCount = 0 then
  begin
    Eop := True;
    Exit(-1);
  end;
  Node := 0;
  repeat
    if BitPos >= DataSize * 8 then
    begin
      Eop := True;
      Exit(-1);
    end;
    Node := Book^.Tree[Node * 2 + Integer((Data[BitPos shr 3] shr (BitPos and 7)) and 1)];
    Inc(BitPos);
    if Node = 0 then
      Fail('a code that no entry has');
  until Node < 0;
  Result := -Node - 1;
end;

{ The entries' codes, like the specification assigns them (each entry the
  lowest code of its length still free), into the tree and the lookup. }
procedure TDecoder.BuildHuffman(var Book: TCodebook);
var
  Available: array [0..32] of Cardinal;
  I, J, Len, Z, Y, Node, Next, B, Used: Integer;
  Code, Res, Rev: Cardinal;
  First: Boolean;
begin
  SetLength(Book.Fast, FastSize);
  for I := 0 to FastSize - 1 do
    Book.Fast[I] := 0;
  Used := 0;
  for I := 0 to Book.Entries - 1 do
    if Book.Lengths[I] <> 0 then
      Inc(Used);
  SetLength(Book.Tree, Max(2, Used * 4 + 4));
  for I := 0 to High(Book.Tree) do
    Book.Tree[I] := 0;
  Book.TreeCount := 0;
  if Used = 0 then
    Exit;
  Book.TreeCount := 1;
  FillChar(Available, SizeOf(Available), 0);
  First := True;
  for I := 0 to Book.Entries - 1 do
  begin
    Len := Book.Lengths[I];
    if Len = 0 then
      Continue;
    if First then
    begin
      { the first entry: all zeros }
      Res := 0;
      for J := 1 to Len do
        Available[J] := Cardinal(1) shl (32 - J);
      First := False;
    end else
    begin
      Z := Len;
      while (Z > 0) and (Available[Z] = 0) do
        Dec(Z);
      if Z = 0 then
        Fail('an oversubscribed codebook');
      Res := Available[Z];
      Available[Z] := 0;
      if Z <> Len then
        for Y := Len downto Z + 1 do
          Available[Y] := Res + (Cardinal(1) shl (32 - Y));
    end;
    { the code's Len bits, the first one read at the top of Res }
    Code := Res shr (32 - Len);
    if Len <= FastBits then
    begin
      { the lookup is by the bits in the order read: the first at bit 0 }
      Rev := 0;
      for J := 0 to Len - 1 do
        if (Code shr (Len - 1 - J)) and 1 <> 0 then
          Rev := Rev or (Cardinal(1) shl J);
      J := Rev;
      while J < FastSize do
      begin
        Book.Fast[J] := (I shl 5) or Len;
        Inc(J, 1 shl Len);
      end;
    end;
    Node := 0;
    for J := Len - 1 downto 0 do
    begin
      B := (Code shr J) and 1;
      if J = 0 then
        Book.Tree[Node * 2 + B] := -(I + 1)
      else
      begin
        Next := Book.Tree[Node * 2 + B];
        if Next <= 0 then
        begin
          if Book.TreeCount * 2 + 2 > Length(Book.Tree) then
            SetLength(Book.Tree, Length(Book.Tree) * 2);
          Next := Book.TreeCount;
          Book.Tree[Next * 2] := 0;
          Book.Tree[Next * 2 + 1] := 0;
          Inc(Book.TreeCount);
          Book.Tree[Node * 2 + B] := Next;
        end;
        Node := Next;
      end;
    end;
  end;
end;

function FloatUnpack(const X: Cardinal): Double;
var
  Mantissa: Double;
  Exponent: Integer;
begin
  Mantissa := X and $1FFFFF;
  if X and $80000000 <> 0 then
    Mantissa := -Mantissa;
  Exponent := (X and $7FE00000) shr 21;
  Result := Mantissa * Power(2, Exponent - 788);
end;

{ The largest R with R ^ Dims <= Entries. }
function Lookup1Values(const Entries, Dims: Integer): Integer;

  function Fits(const R: Integer): Boolean;
  var
    P: Int64;
    I: Integer;
  begin
    P := 1;
    for I := 1 to Dims do
    begin
      P := P * R;
      if P > Entries then
        Exit(False);
    end;
    Result := True;
  end;

begin
  Result := Floor(Exp(Ln(Entries) / Dims));
  while Fits(Result + 1) do
    Inc(Result);
  while (Result > 0) and not Fits(Result) do
    Dec(Result);
end;

procedure TDecoder.ReadCodebook(var Book: TCodebook);
var
  I, J, Len, Count, Values, ValueBits, Divisor, Off: Integer;
  Ordered, Sparse, Sequence: Boolean;
  MinValue, Delta, Last, V: Double;
  Mult: array of Integer;
begin
  if Bits(24) <> $564342 then
    Fail('no codebook where one is expected');
  Book.Dims := Bits(16);
  Book.Entries := Bits(24);
  if (Book.Dims = 0) or (Book.Entries = 0) then
    Fail('an empty codebook');
  SetLength(Book.Lengths, Book.Entries);
  Ordered := Bit <> 0;
  if not Ordered then
  begin
    Sparse := Bit <> 0;
    for I := 0 to Book.Entries - 1 do
      if Sparse and (Bit = 0) then
        Book.Lengths[I] := 0
      else
        Book.Lengths[I] := Bits(5) + 1;
  end else
  begin
    I := 0;
    Len := Bits(5) + 1;
    while I < Book.Entries do
    begin
      Count := Bits(ILog(Book.Entries - I));
      if (I + Count > Book.Entries) or (Len > 32) then
        Fail('a bad ordered codebook');
      for J := I to I + Count - 1 do
        Book.Lengths[J] := Len;
      Inc(I, Count);
      Inc(Len);
    end;
  end;
  if Eop then
    Fail('the setup header ends in a codebook');
  BuildHuffman(Book);

  Book.LookupType := Bits(4);
  Book.Vectors := nil;
  if Book.LookupType = 0 then
    Exit;
  if Book.LookupType > 2 then
    Fail('an unknown codebook lookup type');
  MinValue := FloatUnpack(Bits(32));
  Delta := FloatUnpack(Bits(32));
  ValueBits := Bits(4) + 1;
  Sequence := Bit <> 0;
  if Book.LookupType = 1 then
    Values := Lookup1Values(Book.Entries, Book.Dims)
  else
    Values := Book.Entries * Book.Dims;
  SetLength(Mult, Values);
  for I := 0 to Values - 1 do
    Mult[I] := Bits(ValueBits);
  if Eop then
    Fail('the setup header ends in a codebook');
  { every entry's vector }
  SetLength(Book.Vectors, Book.Entries * Book.Dims);
  for I := 0 to Book.Entries - 1 do
  begin
    Last := 0;
    Divisor := 1;
    for J := 0 to Book.Dims - 1 do
    begin
      if Book.LookupType = 1 then
      begin
        Off := (I div Divisor) mod Values;
        { (no overflow: past the entries' count the quotient is 0) }
        if Int64(Divisor) * Values > Book.Entries then
          Divisor := Book.Entries + 1
        else
          Divisor := Divisor * Values;
      end else
        Off := I * Book.Dims + J;
      V := Mult[Off] * Delta + MinValue + Last;
      if Sequence then
        Last := V;
      Book.Vectors[I * Book.Dims + J] := V;
    end;
  end;
end;

procedure TDecoder.ReadIdentification;
var
  I: Integer;
begin
  if Bits(32) <> 0 then
    Fail('an unknown version');
  Channels := Bits(8);
  Rate := Bits(32);
  Bits(32);
  Bits(32);
  Bits(32);
  BlockSize[0] := 1 shl Bits(4);
  BlockSize[1] := 1 shl Bits(4);
  if (Channels < 1) or (Channels > 8) or (Rate <= 0) or (BlockSize[0] < 64) or
     (BlockSize[1] < BlockSize[0]) or (BlockSize[1] > 8192) or Eop then
    Fail('a bad identification header');
  for I := 0 to 255 do
    InverseDb[I] := Power(10, 7 * (I - 255) / 256);
end;

procedure TDecoder.ReadSetup;
var
  Count, I, J, K, C, MaxClass, RangeBits, Low, High, LowBits: Integer;
  F: ^TFloor1;
  R: ^TResidue;
  M: ^TMapping;
  Cascade: array [0..63] of Integer;
  Swapped: Boolean;
begin
  Count := Bits(8) + 1;
  SetLength(Books, Count);
  for I := 0 to Count - 1 do
    ReadCodebook(Books[I]);

  { time domain transforms: placeholders }
  Count := Bits(6) + 1;
  for I := 0 to Count - 1 do
    if Bits(16) <> 0 then
      Fail('a time domain transform');

  Count := Bits(6) + 1;
  SetLength(Floors, Count);
  for I := 0 to Count - 1 do
  begin
    if Bits(16) <> 1 then
      Fail('floor type 0 (an old encoder''s file) is not read');
    F := @Floors[I];
    F^.Partitions := Bits(5);
    MaxClass := -1;
    for J := 0 to F^.Partitions - 1 do
    begin
      F^.PartitionClass[J] := Bits(4);
      MaxClass := Max(MaxClass, F^.PartitionClass[J]);
    end;
    for J := 0 to MaxClass do
    begin
      F^.ClassDims[J] := Bits(3) + 1;
      F^.ClassSubs[J] := Bits(2);
      F^.ClassMaster[J] := 0;
      if F^.ClassSubs[J] <> 0 then
      begin
        F^.ClassMaster[J] := Bits(8);
        if F^.ClassMaster[J] >= Length(Books) then
          Fail('a floor names a codebook that is not there');
      end;
      for K := 0 to (1 shl F^.ClassSubs[J]) - 1 do
      begin
        F^.SubclassBooks[J, K] := Integer(Bits(8)) - 1;
        if F^.SubclassBooks[J, K] >= Length(Books) then
          Fail('a floor names a codebook that is not there');
      end;
    end;
    F^.Multiplier := Bits(2) + 1;
    RangeBits := Bits(4);
    F^.X[0] := 0;
    F^.X[1] := 1 shl RangeBits;
    F^.Values := 2;
    for J := 0 to F^.Partitions - 1 do
    begin
      C := F^.PartitionClass[J];
      for K := 0 to F^.ClassDims[C] - 1 do
      begin
        if F^.Values > 64 then
          Fail('a floor with too many points');
        F^.X[F^.Values] := Bits(RangeBits);
        Inc(F^.Values);
      end;
    end;
    { the points by their X }
    for J := 0 to F^.Values - 1 do
      F^.Sorted[J] := J;
    repeat
      Swapped := False;
      for J := 0 to F^.Values - 2 do
        if F^.X[F^.Sorted[J]] > F^.X[F^.Sorted[J + 1]] then
        begin
          K := F^.Sorted[J];
          F^.Sorted[J] := F^.Sorted[J + 1];
          F^.Sorted[J + 1] := K;
          Swapped := True;
        end;
    until not Swapped;
    { each point's neighbors among the points before it: the nearest X
      below and above }
    for J := 2 to F^.Values - 1 do
    begin
      Low := 0;
      High := 1;
      for K := 0 to J - 1 do
      begin
        if (F^.X[K] < F^.X[J]) and (F^.X[K] > F^.X[Low]) then
          Low := K;
        if (F^.X[K] > F^.X[J]) and (F^.X[K] < F^.X[High]) then
          High := K;
      end;
      F^.Low[J] := Low;
      F^.High[J] := High;
    end;
  end;

  Count := Bits(6) + 1;
  SetLength(Residues, Count);
  for I := 0 to Count - 1 do
  begin
    R := @Residues[I];
    R^.Kind := Bits(16);
    if R^.Kind > 2 then
      Fail('an unknown residue type');
    R^.First := Bits(24);
    R^.Last := Bits(24);
    R^.PartitionSize := Bits(24) + 1;
    R^.Classifications := Bits(6) + 1;
    R^.ClassBook := Bits(8);
    if R^.ClassBook >= Length(Books) then
      Fail('a residue names a codebook that is not there');
    for J := 0 to R^.Classifications - 1 do
    begin
      LowBits := Bits(3);
      Cascade[J] := LowBits;
      if Bit <> 0 then
        Cascade[J] := Cascade[J] or (Integer(Bits(5)) shl 3);
    end;
    for J := 0 to R^.Classifications - 1 do
      for K := 0 to 7 do
        if (Cascade[J] shr K) and 1 <> 0 then
        begin
          R^.Books[J, K] := Bits(8);
          if R^.Books[J, K] >= Length(Books) then
            Fail('a residue names a codebook that is not there');
        end else
          R^.Books[J, K] := -1;
  end;

  Count := Bits(6) + 1;
  SetLength(Mappings, Count);
  for I := 0 to Count - 1 do
  begin
    M := @Mappings[I];
    if Bits(16) <> 0 then
      Fail('an unknown mapping type');
    M^.Submaps := 1;
    if Bit <> 0 then
      M^.Submaps := Bits(4) + 1;
    M^.CouplingSteps := 0;
    if Bit <> 0 then
    begin
      M^.CouplingSteps := Bits(8) + 1;
      for J := 0 to M^.CouplingSteps - 1 do
      begin
        M^.Magnitude[J] := Bits(ILog(Channels - 1));
        M^.Angle[J] := Bits(ILog(Channels - 1));
        if (M^.Magnitude[J] >= Channels) or (M^.Angle[J] >= Channels) or
           (M^.Magnitude[J] = M^.Angle[J]) then
          Fail('a bad channel coupling');
      end;
    end;
    if Bits(2) <> 0 then
      Fail('a bad mapping');
    for J := 0 to Channels - 1 do
      M^.Mux[J] := 0;
    if M^.Submaps > 1 then
      for J := 0 to Channels - 1 do
      begin
        M^.Mux[J] := Bits(4);
        if M^.Mux[J] >= M^.Submaps then
          Fail('a bad mapping');
      end;
    for J := 0 to M^.Submaps - 1 do
    begin
      Bits(8);
      M^.SubmapFloor[J] := Bits(8);
      M^.SubmapResidue[J] := Bits(8);
      if (M^.SubmapFloor[J] >= Length(Floors)) or (M^.SubmapResidue[J] >= Length(Residues)) then
        Fail('a mapping names a floor or residue that is not there');
    end;
  end;

  Count := Bits(6) + 1;
  SetLength(Modes, Count);
  for I := 0 to Count - 1 do
  begin
    Modes[I].BlockFlag := Bit <> 0;
    if (Bits(16) <> 0) or (Bits(16) <> 0) then
      Fail('a bad mode');
    Modes[I].Mapping := Bits(8);
    if Modes[I].Mapping >= Length(Mappings) then
      Fail('a mode names a mapping that is not there');
  end;
  if (Bit = 0) or Eop then
    Fail('the setup header is cut off');

  for I := 0 to 1 do
  begin
    InitMdct(Mdct[I], BlockSize[I]);
    { the Vorbis window's rising half, BlockSize / 2 long }
    SetLength(Windows[I], BlockSize[I] div 2);
    for J := 0 to BlockSize[I] div 2 - 1 do
      Windows[I][J] := Sin(Pi / 2 * Sqr(Sin((J + 0.5) / (BlockSize[I] div 2) * Pi / 2)));
  end;
  SetLength(Output, Channels);
end;

{ The inverse MDCT of N / 2 coefficients is, but for the order and signs
  of its N outputs, the DCT-IV of them; that one is an FFT of N / 4 complex
  points with a twiddle before and after it. }
procedure TDecoder.InitMdct(var M: TMdct; const N: Integer);
var
  Half, Quarter, I, J, B, LogN: Integer;
begin
  M.N := N;
  Half := N div 2;
  Quarter := N div 4;
  SetLength(M.Twiddle, Quarter);
  for I := 0 to Quarter - 1 do
  begin
    M.Twiddle[I].Re := Cos(Pi * (I + 0.125) / Half);
    M.Twiddle[I].Im := -Sin(Pi * (I + 0.125) / Half);
  end;
  SetLength(M.FftCos, Quarter div 2);
  SetLength(M.FftSin, Quarter div 2);
  for I := 0 to Quarter div 2 - 1 do
  begin
    M.FftCos[I] := Cos(2 * Pi * I / Quarter);
    M.FftSin[I] := -Sin(2 * Pi * I / Quarter);
  end;
  LogN := ILog(Quarter) - 1;
  SetLength(M.Reverse, Quarter);
  for I := 0 to Quarter - 1 do
  begin
    J := 0;
    for B := 0 to LogN - 1 do
      if (I shr B) and 1 <> 0 then
        J := J or (1 shl (LogN - 1 - B));
    M.Reverse[I] := J;
  end;
  SetLength(M.Work, Quarter);
  SetLength(M.Dct, Half);
end;

procedure TDecoder.InverseMdct(var M: TMdct; const Spectrum: PSingle; const Dest: PSingle);
var
  Half, Quarter, I, J, K, Size, HalfSize, Step: Integer;
  A, B, T: TComplex;
  W: ^TComplex;
  Work: ^TComplex;
  Wr, Wi, Re, Im: Single;
  C: PSingle;
begin
  Half := M.N div 2;
  Quarter := M.N div 4;
  Work := @M.Work[0];
  { the twiddle before, into bit reversed order }
  for K := 0 to Quarter - 1 do
  begin
    Re := Spectrum[2 * K];
    Im := Spectrum[Half - 1 - 2 * K];
    W := @M.Twiddle[K];
    J := M.Reverse[K];
    Work[J].Re := Re * W^.Re - Im * W^.Im;
    Work[J].Im := Re * W^.Im + Im * W^.Re;
  end;
  { the FFT }
  Size := 2;
  while Size <= Quarter do
  begin
    HalfSize := Size div 2;
    Step := Quarter div Size;
    I := 0;
    while I < Quarter do
    begin
      for J := 0 to HalfSize - 1 do
      begin
        Wr := M.FftCos[J * Step];
        Wi := M.FftSin[J * Step];
        A := Work[I + J];
        B := Work[I + J + HalfSize];
        T.Re := B.Re * Wr - B.Im * Wi;
        T.Im := B.Re * Wi + B.Im * Wr;
        Work[I + J].Re := A.Re + T.Re;
        Work[I + J].Im := A.Im + T.Im;
        Work[I + J + HalfSize].Re := A.Re - T.Re;
        Work[I + J + HalfSize].Im := A.Im - T.Im;
      end;
      Inc(I, Size);
    end;
    Size := Size * 2;
  end;
  { the twiddle after: the DCT-IV }
  C := @M.Dct[0];
  for K := 0 to Quarter - 1 do
  begin
    W := @M.Twiddle[K];
    A := Work[K];
    C[2 * K] := A.Re * W^.Re - A.Im * W^.Im;
    C[Half - 1 - 2 * K] := -(A.Re * W^.Im + A.Im * W^.Re);
  end;
  { its N outputs: y[i] = c[i + N/4] for the first quarter, -c[3N/4 - 1 - i]
    for the middle half, -c[i - 3N/4] for the last quarter }
  for I := 0 to Quarter - 1 do
    Dest[I] := C[I + Quarter];
  for I := Quarter to 3 * Quarter - 1 do
    Dest[I] := -C[3 * Quarter - 1 - I];
  for I := 3 * Quarter to M.N - 1 do
    Dest[I] := -C[I - 3 * Quarter];
end;

function RenderPoint(const X0, Y0, X1, Y1, X: Integer): Integer;
var
  Dy, Adx, Err, Off: Integer;
begin
  Dy := Y1 - Y0;
  Adx := X1 - X0;
  Err := Abs(Dy) * (X - X0);
  Off := Err div Adx;
  if Dy < 0 then
    Result := Y0 - Off
  else
    Result := Y0 + Off;
end;

{ A floor's curve of a channel into Curve (N2 values, the factors of the
  spectrum); False: the channel is silent in this block. }
function TDecoder.DecodeFloor(const F: TFloor1; const N2: Integer; const Curve: PSingle): Boolean;
const
  Ranges: array [1..4] of Integer = (256, 128, 86, 64);
var
  Y, FinalY: array [0..64] of Integer;
  Step2: array [0..64] of Boolean;
  Range, I, J, Offset, C, CDim, CBits, CSub, CVal, Book, Low, High, Predicted, Val: Integer;
  HighRoom, LowRoom, Room, Lx, Ly, Hx, Hy, P: Integer;

  procedure RenderLine(const X0, Y0, X1, Y1: Integer);
  var
    Dy, Adx, Ady, Base, X, Yy, Err, Sy, Limit: Integer;
  begin
    Dy := Y1 - Y0;
    Adx := X1 - X0;
    Ady := Abs(Dy);
    Base := Dy div Adx;
    X := X0;
    Yy := Y0;
    Err := 0;
    if Dy < 0 then
      Sy := Base - 1
    else
      Sy := Base + 1;
    Ady := Ady - Abs(Base) * Adx;
    Limit := Min(X1, N2);
    if X < Limit then
      Curve[X] := InverseDb[Yy and 255];
    Inc(X);
    while X < Limit do
    begin
      Err := Err + Ady;
      if Err >= Adx then
      begin
        Err := Err - Adx;
        Yy := Yy + Sy;
      end else
        Yy := Yy + Base;
      Curve[X] := InverseDb[EnsureRange(Yy, 0, 255)];
      Inc(X);
    end;
  end;

begin
  if Bit = 0 then
    Exit(False);
  Range := Ranges[F.Multiplier];
  Y[0] := Bits(ILog(Range - 1));
  Y[1] := Bits(ILog(Range - 1));
  Offset := 2;
  for I := 0 to F.Partitions - 1 do
  begin
    C := F.PartitionClass[I];
    CDim := F.ClassDims[C];
    CBits := F.ClassSubs[C];
    CSub := (1 shl CBits) - 1;
    CVal := 0;
    if CBits > 0 then
    begin
      CVal := DecodeScalar(@Books[F.ClassMaster[C]]);
      if CVal < 0 then
        Exit(False);
    end;
    for J := 0 to CDim - 1 do
    begin
      Book := F.SubclassBooks[C, CVal and CSub];
      CVal := CVal shr CBits;
      if Book >= 0 then
      begin
        Y[Offset + J] := DecodeScalar(@Books[Book]);
        if Y[Offset + J] < 0 then
          Exit(False);
      end else
        Y[Offset + J] := 0;
    end;
    Inc(Offset, CDim);
  end;
  if Eop then
    Exit(False);

  { the points' heights from their differences to the lines between
    their neighbors }
  Step2[0] := True;
  Step2[1] := True;
  FinalY[0] := Y[0];
  FinalY[1] := Y[1];
  for I := 2 to F.Values - 1 do
  begin
    Low := F.Low[I];
    High := F.High[I];
    Predicted := RenderPoint(F.X[Low], FinalY[Low], F.X[High], FinalY[High], F.X[I]);
    Val := Y[I];
    HighRoom := Range - Predicted;
    LowRoom := Predicted;
    if HighRoom < LowRoom then
      Room := HighRoom * 2
    else
      Room := LowRoom * 2;
    if Val <> 0 then
    begin
      Step2[Low] := True;
      Step2[High] := True;
      Step2[I] := True;
      if Val >= Room then
      begin
        if HighRoom > LowRoom then
          FinalY[I] := Val - LowRoom + Predicted
        else
          FinalY[I] := Predicted - Val + HighRoom - 1;
      end else
      if Odd(Val) then
        FinalY[I] := Predicted - (Val + 1) div 2
      else
        FinalY[I] := Predicted + Val div 2;
    end else
    begin
      Step2[I] := False;
      FinalY[I] := Predicted;
    end;
  end;

  { the curve: lines between the points that are used, by their X }
  Hx := 0;
  Lx := 0;
  Ly := FinalY[F.Sorted[0]] * F.Multiplier;
  Hy := Ly;
  for I := 1 to F.Values - 1 do
  begin
    P := F.Sorted[I];
    if Step2[P] then
    begin
      Hy := FinalY[P] * F.Multiplier;
      Hx := F.X[P];
      if Hx > Lx then
        RenderLine(Lx, Ly, Hx, Hy);
      Lx := Hx;
      Ly := Hy;
    end;
  end;
  if Hx < N2 then
    for I := Hx to N2 - 1 do
      Curve[I] := InverseDb[EnsureRange(Hy, 0, 255)];
  Result := True;
end;

{ The residue of Count vectors (N2 values each; for type 2 they are
  interleaved in the bitstream), added to them. }
procedure TDecoder.DecodeResidue(const R: TResidue; const Vectors: array of PSingle;
  const Skip: array of Boolean; const Count, N2: Integer);
var
  Size, LimitFirst, LimitLast, ClassWords, Partitions, Pass, PartitionCount, I, J, K, Temp, Ch: Integer;
  VqClass, VqBook, Offset, N, Entry, Dims, Pos, Step, Used: Integer;
  Classes: array of TIntArray;
  Book: PCodebook;
  V: PSingle;
  Inter: TSingleArray;
  AnyUsed: Boolean;
  Target: PSingle;
begin
  Used := Count;
  Inter := nil;
  if R.Kind = 2 then
  begin
    { one vector of all the channels' values, a value of each in turn }
    AnyUsed := False;
    for I := 0 to Count - 1 do
      if not Skip[I] then
        AnyUsed := True;
    if not AnyUsed then
      Exit;
    Size := N2 * Count;
    SetLength(Inter, Size);
    for I := 0 to Size - 1 do
      Inter[I] := 0;
    Used := 1;
  end else
    Size := N2;
  LimitFirst := Min(R.First, Size);
  LimitLast := Min(R.Last, Size);
  Book := @Books[R.ClassBook];
  ClassWords := Book^.Dims;
  N := R.PartitionSize;
  Partitions := (LimitLast - LimitFirst) div N;
  if Partitions <= 0 then
    Exit;
  SetLength(Classes, Used);
  for I := 0 to Used - 1 do
    SetLength(Classes[I], Partitions + ClassWords);

  for Pass := 0 to 7 do
  begin
    PartitionCount := 0;
    while PartitionCount < Partitions do
    begin
      if Pass = 0 then
        for J := 0 to Used - 1 do
          if (R.Kind = 2) or not Skip[J] then
          begin
            Temp := DecodeScalar(Book);
            if Temp < 0 then
              Break;
            for I := ClassWords - 1 downto 0 do
            begin
              Classes[J][I + PartitionCount] := Temp mod R.Classifications;
              Temp := Temp div R.Classifications;
            end;
          end;
      if Eop then
        Break;
      I := 0;
      while (I < ClassWords) and (PartitionCount < Partitions) do
      begin
        for J := 0 to Used - 1 do
          if (R.Kind = 2) or not Skip[J] then
          begin
            VqClass := Classes[J][PartitionCount];
            VqBook := R.Books[VqClass, Pass];
            if VqBook < 0 then
              Continue;
            if Books[VqBook].Vectors = nil then
              Fail('a residue codebook without vectors');
            Dims := Books[VqBook].Dims;
            Offset := LimitFirst + PartitionCount * N;
            if R.Kind = 2 then
              Target := @Inter[0]
            else
              Target := Vectors[J];
            if R.Kind = 0 then
            begin
              Step := N div Dims;
              for K := 0 to Step - 1 do
              begin
                Entry := DecodeScalar(@Books[VqBook]);
                if Entry < 0 then
                  Break;
                V := @Books[VqBook].Vectors[Entry * Dims];
                for Ch := 0 to Dims - 1 do
                  Target[Offset + K + Ch * Step] := Target[Offset + K + Ch * Step] + V[Ch];
              end;
            end else
            begin
              Pos := 0;
              while Pos < N do
              begin
                Entry := DecodeScalar(@Books[VqBook]);
                if Entry < 0 then
                  Break;
                V := @Books[VqBook].Vectors[Entry * Dims];
                for Ch := 0 to Dims - 1 do
                  if Pos + Ch < N then
                    Target[Offset + Pos + Ch] := Target[Offset + Pos + Ch] + V[Ch];
                Inc(Pos, Dims);
              end;
            end;
            if Eop then
              Break;
          end;
        if Eop then
          Break;
        Inc(PartitionCount);
        Inc(I);
      end;
      if Eop then
        Break;
    end;
    if Eop then
      Break;
  end;

  if R.Kind = 2 then
    for I := 0 to N2 - 1 do
      for J := 0 to Count - 1 do
        Vectors[J][I] := Vectors[J][I] + Inter[I * Count + J];
end;

procedure TDecoder.Consume(const Count: PtrInt);
var
  Ch: Integer;
  I, Rest: PtrInt;
begin
  if Count <= 0 then
    Exit;
  Rest := Filled - Count;
  for Ch := 0 to Channels - 1 do
  begin
    if Rest > 0 then
      Move(Output[Ch][Count], Output[Ch][0], Rest * SizeOf(Single));
    for I := Max(Rest, 0) to Filled - 1 do
      Output[Ch][I] := 0;
  end;
  Filled := Max(Rest, 0);
  Dec(OutputCount, Count);
  Dec(Center, Count);
end;

procedure TDecoder.ResetOutput;
var
  Ch: Integer;
  I: PtrInt;
begin
  for Ch := 0 to Channels - 1 do
    for I := 0 to High(Output[Ch]) do
      Output[Ch][I] := 0;
  HasBlock := False;
  PrevSize := 0;
  Center := 0;
  OutputCount := 0;
  Filled := 0;
end;

procedure TDecoder.DecodeAudio;
var
  ModeNumber, N, N2, I, J, K, Ch, SubCount: Integer;
  LongBlock, PrevLong, NextLong: Boolean;
  Map: ^TMapping;
  Spectra, Curves: array of TSingleArray;
  NoResidue, HasFloor: array of Boolean;
  SubVectors: array of PSingle;
  SubSkip: array of Boolean;
  Block: TSingleArray;
  M, A, NewM, NewA: Single;
  LeftStart, LeftEnd, LeftN, RightStart, RightEnd, RightN: Integer;
  Start, NewCenter, Needed, P: PtrInt;
  W: Single;
  LeftWindow, RightWindow: PSingle;
begin
  if Bit <> 0 then
    Exit; { not an audio packet }
  ModeNumber := Bits(ILog(Length(Modes) - 1));
  if Eop or (ModeNumber >= Length(Modes)) then
    Exit;
  LongBlock := Modes[ModeNumber].BlockFlag;
  N := BlockSize[Ord(LongBlock)];
  N2 := N div 2;
  PrevLong := True;
  NextLong := True;
  if LongBlock then
  begin
    PrevLong := Bit <> 0;
    NextLong := Bit <> 0;
  end;
  Map := @Mappings[Modes[ModeNumber].Mapping];

  SetLength(Spectra, Channels);
  SetLength(Curves, Channels);
  SetLength(NoResidue, Channels);
  SetLength(HasFloor, Channels);
  for Ch := 0 to Channels - 1 do
  begin
    SetLength(Spectra[Ch], N2);
    SetLength(Curves[Ch], N2);
    for I := 0 to N2 - 1 do
      Spectra[Ch][I] := 0;
    HasFloor[Ch] := DecodeFloor(Floors[Map^.SubmapFloor[Map^.Mux[Ch]]], N2, @Curves[Ch][0]);
    NoResidue[Ch] := not HasFloor[Ch];
  end;
  { a coupled pair is decoded when either of the two has a floor }
  for I := 0 to Map^.CouplingSteps - 1 do
    if not NoResidue[Map^.Magnitude[I]] or not NoResidue[Map^.Angle[I]] then
    begin
      NoResidue[Map^.Magnitude[I]] := False;
      NoResidue[Map^.Angle[I]] := False;
    end;

  SetLength(SubVectors, Channels);
  SetLength(SubSkip, Channels);
  for I := 0 to Map^.Submaps - 1 do
  begin
    SubCount := 0;
    for Ch := 0 to Channels - 1 do
      if Map^.Mux[Ch] = I then
      begin
        SubVectors[SubCount] := @Spectra[Ch][0];
        SubSkip[SubCount] := NoResidue[Ch];
        Inc(SubCount);
      end;
    if SubCount > 0 then
      DecodeResidue(Residues[Map^.SubmapResidue[I]], SubVectors, SubSkip, SubCount, N2);
  end;

  { magnitude and angle back to the two channels }
  for I := Map^.CouplingSteps - 1 downto 0 do
    for J := 0 to N2 - 1 do
    begin
      M := Spectra[Map^.Magnitude[I]][J];
      A := Spectra[Map^.Angle[I]][J];
      if M > 0 then
      begin
        if A > 0 then
        begin
          NewM := M;
          NewA := M - A;
        end else
        begin
          NewA := M;
          NewM := M + A;
        end;
      end else
      if A > 0 then
      begin
        NewM := M;
        NewA := M + A;
      end else
      begin
        NewA := M;
        NewM := M - A;
      end;
      Spectra[Map^.Magnitude[I]][J] := NewM;
      Spectra[Map^.Angle[I]][J] := NewA;
    end;

  { the window's slopes: a long block next to a short one slopes over
    the short one's half only }
  if LongBlock and not PrevLong then
  begin
    LeftN := BlockSize[0] div 2;
    LeftStart := N div 4 - BlockSize[0] div 4;
    LeftWindow := @Windows[0][0];
  end else
  begin
    LeftN := N2;
    LeftStart := 0;
    LeftWindow := @Windows[Ord(LongBlock)][0];
  end;
  LeftEnd := LeftStart + LeftN;
  if LongBlock and not NextLong then
  begin
    RightN := BlockSize[0] div 2;
    RightStart := N * 3 div 4 - BlockSize[0] div 4;
    RightWindow := @Windows[0][0];
  end else
  begin
    RightN := N2;
    RightStart := N2;
    RightWindow := @Windows[Ord(LongBlock)][0];
  end;
  RightEnd := RightStart + RightN;

  { where this block's samples go: its middle is a quarter of the last
    block and a quarter of this one after the last one's middle }
  if HasBlock then
    NewCenter := Center + PrevSize div 4 + N div 4
  else
    NewCenter := 0;
  Start := NewCenter - N2;
  Needed := Start + N;
  if Needed > Filled then
    Filled := Needed;
  if Needed > 0 then
    for Ch := 0 to Channels - 1 do
      if Length(Output[Ch]) < Needed then
      begin
        K := Length(Output[Ch]);
        SetLength(Output[Ch], Max(Needed, K * 2 + 65536));
        for P := K to High(Output[Ch]) do
          Output[Ch][P] := 0;
      end;

  SetLength(Block, N);
  for Ch := 0 to Channels - 1 do
  begin
    if not HasFloor[Ch] then
      Continue;
    for I := 0 to N2 - 1 do
      Spectra[Ch][I] := Spectra[Ch][I] * Curves[Ch][I];
    InverseMdct(Mdct[Ord(LongBlock)], @Spectra[Ch][0], @Block[0]);
    for I := Max(LeftStart, 0) to RightEnd - 1 do
    begin
      P := Start + I;
      if P < 0 then
        Continue;
      if I < LeftEnd then
        W := LeftWindow[I - LeftStart]
      else
      if I < RightStart then
        W := 1
      else
        W := RightWindow[RightN - 1 - (I - RightStart)];
      Output[Ch][P] := Output[Ch][P] + Block[I] * W;
    end;
  end;
  { what is complete: up to this block's middle }
  if HasBlock then
    OutputCount := NewCenter;
  HasBlock := True;
  PrevSize := N;
  Center := NewCenter;
end;

{ The packets of an Ogg file's first logical stream, one after another. }
type
  TOggReader = record
    Data: PByte;
    Size, Pos: PtrInt;
    Serial: Cardinal;
    HasSerial: Boolean;
    { the last page's granule position: the stream's samples }
    Granule: Int64;
    Packet: array of Byte;
    PacketSize: PtrInt;
    { the segments left of the page being read }
    Segments: array [0..254] of Byte;
    SegmentCount, SegmentIndex: Integer;
    PageData: PtrInt;
    Skipping: Boolean;
  end;

function OggNextPage(var O: TOggReader): Boolean;
var
  P: PByte;
  Count, I: Integer;
  Total: PtrInt;
  PageSerial: Cardinal;
begin
  while True do
  begin
    if O.Pos + 27 > O.Size then
      Exit(False);
    P := O.Data + O.Pos;
    if (P[0] <> Ord('O')) or (P[1] <> Ord('g')) or (P[2] <> Ord('g')) or (P[3] <> Ord('S')) then
    begin
      { junk between pages: on to the next capture pattern }
      Inc(O.Pos);
      Continue;
    end;
    Count := P[26];
    if O.Pos + 27 + Count > O.Size then
      Exit(False);
    Total := 0;
    for I := 0 to Count - 1 do
      Total := Total + P[27 + I];
    if O.Pos + 27 + Count + Total > O.Size then
      Exit(False);
    PageSerial := PCardinal(P + 14)^;
    if not O.HasSerial then
    begin
      O.Serial := PageSerial;
      O.HasSerial := True;
    end;
    O.Pos := O.Pos + 27 + Count + Total;
    if PageSerial <> O.Serial then
      Continue; { another stream's page }
    if PInt64(P + 6)^ >= 0 then
      O.Granule := PInt64(P + 6)^;
    Move(P[27], O.Segments[0], Count);
    O.SegmentCount := Count;
    O.SegmentIndex := 0;
    O.PageData := (P - O.Data) + 27 + Count;
    Exit(True);
  end;
end;

{ The next packet into O.Packet; False at the end. }
function OggNextPacket(var O: TOggReader): Boolean;
var
  Len: Integer;
begin
  O.PacketSize := 0;
  while True do
  begin
    if O.SegmentIndex >= O.SegmentCount then
      if not OggNextPage(O) then
        Exit(O.PacketSize > 0);
    while O.SegmentIndex < O.SegmentCount do
    begin
      Len := O.Segments[O.SegmentIndex];
      Inc(O.SegmentIndex);
      if O.PacketSize + Len > Length(O.Packet) then
        SetLength(O.Packet, (O.PacketSize + Len) * 2 + 4096);
      if Len > 0 then
        Move(O.Data[O.PageData], O.Packet[O.PacketSize], Len);
      Inc(O.PageData, Len);
      Inc(O.PacketSize, Len);
      { a segment shorter than 255 ends the packet }
      if Len < 255 then
        Exit(True);
    end;
  end;
end;

function IsHeader(const O: TOggReader; const Kind: Byte): Boolean;
const
  Name: array [0..5] of AnsiChar = 'vorbis';
begin
  Result := (O.PacketSize >= 7) and (O.Packet[0] = Kind) and CompareMem(@O.Packet[1], @Name[0], 6);
end;

{ The granule position of the stream's last page: its samples. }
function OggLastGranule(const Data: PByte; const Size: PtrInt): Int64;
var
  O: TOggReader;
begin
  O := Default(TOggReader);
  O.Data := Data;
  O.Size := Size;
  while OggNextPage(O) do
    ;
  Result := O.Granule;
end;

type
  POggReader = ^TOggReader;

{ TVorbisStream }

constructor TVorbisStream.Create(const Data: PByte; const Size: PtrInt);
begin
  inherited Create;
  SetLength(FData, Max(Size, 0));
  if Size > 0 then
    Move(Data^, FData[0], Size);
  New(POggReader(FReader));
  POggReader(FReader)^ := Default(TOggReader);
  FDecoder := TDecoder.Create;
  FTotal := OggLastGranule(PByte(FData), Length(FData));
  Start;
end;

destructor TVorbisStream.Destroy;
begin
  FreeAndNil(FDecoder);
  if FReader <> nil then
    Dispose(POggReader(FReader));
  inherited Destroy;
end;

{ The three headers; the audio packets follow. }
procedure TVorbisStream.Start;
var
  O: POggReader;
  D: TDecoder;
  First: Boolean;
begin
  O := POggReader(FReader);
  D := TDecoder(FDecoder);
  First := D.Channels = 0;
  O^ := Default(TOggReader);
  O^.Data := PByte(FData);
  O^.Size := Length(FData);
  if not OggNextPacket(O^) or not IsHeader(O^, 1) then
    Fail('not an Ogg Vorbis file');
  if First then
  begin
    D.StartPacket(@O^.Packet[7], O^.PacketSize - 7);
    D.ReadIdentification;
  end;
  if not OggNextPacket(O^) or not IsHeader(O^, 3) then
    Fail('no comment header');
  if not OggNextPacket(O^) or not IsHeader(O^, 5) then
    Fail('no setup header');
  if First then
  begin
    D.StartPacket(@O^.Packet[7], O^.PacketSize - 7);
    D.ReadSetup;
  end;
  D.ResetOutput;
  FChannels := D.Channels;
  FRate := D.Rate;
  FEmitted := 0;
  FEnded := False;
end;

procedure TVorbisStream.Rewind;
begin
  Start;
end;

function TVorbisStream.Read(const Dest: PSmallInt; const Frames: Integer): Integer;
var
  O: POggReader;
  D: TDecoder;
  Take, I: PtrInt;
  Ch, V: Integer;
  Source: PSingle;
begin
  Result := 0;
  O := POggReader(FReader);
  D := TDecoder(FDecoder);
  while Result < Frames do
  begin
    { more packets until some samples are complete }
    while (D.OutputCount <= 0) and not FEnded do
    begin
      if not OggNextPacket(O^) then
        FEnded := True
      else
      if O^.PacketSize > 0 then
      try
        D.StartPacket(@O^.Packet[0], O^.PacketSize);
        D.DecodeAudio;
      except
        { a damaged packet: the sound ends here }
        on EDoom3Vorbis do
          FEnded := True;
      end;
    end;
    Take := Min(D.OutputCount, Frames - Result);
    { the last page says where the sound ends (inside the last block) }
    if FTotal > 0 then
      Take := Min(Take, FTotal - FEmitted);
    if Take <= 0 then
      Break;
    for Ch := 0 to FChannels - 1 do
    begin
      Source := @D.Output[Ch][0];
      for I := 0 to Take - 1 do
      begin
        V := Round(Source[I] * 32767);
        if V > 32767 then
          V := 32767
        else
        if V < -32768 then
          V := -32768;
        Dest[(Result + I) * FChannels + Ch] := V;
      end;
    end;
    D.Consume(Take);
    Inc(Result, Take);
    Inc(FEmitted, Take);
  end;
end;

procedure DecodeOggVorbis(const Data: PByte; const Size: PtrInt;
  out Channels, Rate: Integer; out Pcm: TVorbisPcm);
const
  Chunk = 65536;
var
  V: TVorbisStream;
  Count, Got: PtrInt;
begin
  Channels := 0;
  Rate := 0;
  Pcm := nil;
  V := TVorbisStream.Create(Data, Size);
  try
    Channels := V.Channels;
    Rate := V.Rate;
    Count := 0;
    repeat
      if Length(Pcm) < (Count + Chunk) * Channels then
        SetLength(Pcm, Max((Count + Chunk) * Channels, Length(Pcm) * 2));
      Got := V.Read(@Pcm[Count * Channels], Chunk);
      Inc(Count, Got);
    until Got = 0;
    SetLength(Pcm, Count * Channels);
  finally
    V.Free;
  end;
end;

function OggVorbisToWav(const Source: TStream): TMemoryStream;
const
  Riff: array [0..3] of AnsiChar = 'RIFF';
  WaveFmt: array [0..7] of AnsiChar = 'WAVEfmt ';
  DataTag: array [0..3] of AnsiChar = 'data';
var
  Mem: TMemoryStream;
  Channels, Rate: Integer;
  Pcm: TVorbisPcm;
  L: LongWord;
  W: Word;
begin
  Result := nil;
  Mem := TMemoryStream.Create;
  try
    Mem.CopyFrom(Source, Source.Size - Source.Position);
    try
      DecodeOggVorbis(Mem.Memory, Mem.Size, Channels, Rate, Pcm);
    except
      on EDoom3Vorbis do
        Exit;
    end;
  finally
    Mem.Free;
  end;
  Result := TMemoryStream.Create;
  Result.WriteBuffer(Riff, 4);
  L := 36 + Length(Pcm) * 2;
  Result.WriteBuffer(L, 4);
  Result.WriteBuffer(WaveFmt, 8);
  L := 16;
  Result.WriteBuffer(L, 4);
  W := 1;
  Result.WriteBuffer(W, 2);
  W := Channels;
  Result.WriteBuffer(W, 2);
  L := Rate;
  Result.WriteBuffer(L, 4);
  L := Rate * Channels * 2;
  Result.WriteBuffer(L, 4);
  W := Channels * 2;
  Result.WriteBuffer(W, 2);
  W := 16;
  Result.WriteBuffer(W, 2);
  Result.WriteBuffer(DataTag, 4);
  L := Length(Pcm) * 2;
  Result.WriteBuffer(L, 4);
  if Length(Pcm) > 0 then
    Result.WriteBuffer(Pcm[0], Length(Pcm) * 2);
  Result.Position := 0;
end;

end.
