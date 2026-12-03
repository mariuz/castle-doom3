{
  Copyright 2026 Castle Doom 3 contributors.

  This file is part of Castle Doom 3, licensed under the GNU GPL v2 or later.
}

{ Bink 1 videos: the videos of Doom 3 BFG (its idCinematic plays a ".bik"
  where a material names a ".roq": the PDA videos, the in-world screens),
  revision "i", YUV 4:2:0 frames without sound.

  The decoder follows FFmpeg's Bink video decoder (libavcodec/bink.c,
  binkdsp.c and the demuxer libavformat/bink.c, Konstantin Shishkov and
  others, LGPL 2.1 or later; here under the GPL its section 3 allows), the
  only description of the format there is; its tables are in
  doom3bink_tables.inc.

  A file has a header (size, frames, frame rate, flags, audio tracks) and a
  table of the frames' offsets (bit 0: a key frame). A frame has the audio
  tracks' packets, then the video: the planes (Y, then V and U from
  revision "h") one after another, each starting at a 32 bit boundary. A
  plane is coded in rows of 8x8 blocks; for each row the "bundles" of the
  values its blocks use (block types, colors, patterns, motion, DC values,
  runs) are read first, Huffman coded with one of 16 fixed trees whose
  symbols each bundle reorders. Block types: skipped (the previous frame's
  block), 16x16 (its own sub-type, the block scaled up), motion (the
  previous frame's block at an offset), runs of colors in one of 16 scan
  orders, motion plus a residue, intra DCT, a fill, motion plus an inter
  DCT, a two color pattern, raw pixels. Bits are read least significant
  first. }
unit Doom3Bink;

{$mode objfpc}{$H+}
{$R-}{$Q-}

interface

uses
  Classes, SysUtils,
  CastleImages,
  Doom3Roq;

type
  TD3BinkVideo = class(TD3Video)
  strict private
    type
      TBinkTree = record
        Num: Integer;
        Syms: array [0..15] of Byte;
      end;
      TBundle = record
        { bits of an entry count }
        Len: Integer;
        Tree: TBinkTree;
        Data: array of SmallInt;
        { CurDec: the end of the decoded values (-1: the plane's are all
          read), CurPtr: the next value to use }
        CurDec, CurPtr: Integer;
      end;
    var
      FData: TBytes;
      FRevision: Char;
      FFrameRate: Single;
      FHasAlpha, FSwapPlanes: Boolean;
      FAudioTracks: Integer;
      { offsets of the frames, and the file's end after the last }
      FIndex: array of Cardinal;
      { [buffer][plane]: Y, U, V, alpha; FCur is the newest frame }
      FPlanes: array [0..1, 0..3] of TBytes;
      FStride, FRows: array [0..3] of Integer;
      FCur: Integer;
      FBundles: array [0..8] of TBundle;
      FColHigh: array [0..15] of TBinkTree;
      FColLast: Integer;
      FBitPos, FBitEnd: Int64;
      FImage: TRGBAlphaImage;
      FImageFrame: Integer;
      FFailed: Boolean;
    function Peek(const N: Integer): Cardinal; inline;
    function GetBits(const N: Integer): Cardinal; inline;
    function GetBit: Integer; inline;
    function BitsLeft: Int64; inline;
    function GetHuff(const Tree: TBinkTree): Integer;
    procedure ReadTree(out Tree: TBinkTree);
    procedure ReadBundle(const Num: Integer);
    function CheckReadVal(const Num: Integer; out T: Integer): Boolean;
    function ReadBlockTypes(const Num: Integer): Boolean;
    function ReadColors: Boolean;
    function ReadPatterns: Boolean;
    function ReadMotionValues(const Num: Integer): Boolean;
    function ReadDcs(const Num, StartBits: Integer; const HasSign: Boolean): Boolean;
    function ReadRuns: Boolean;
    function GetValue(const Num: Integer): Integer; inline;
    function ReadDctCoeffs(var Block: array of Int32; out CoefCount: Integer;
      var CoefIdx: array of Integer): Integer;
    procedure ReadResidue(var Block: array of SmallInt; MasksCount: Integer);
    function DecodePlane(const PlaneIdx: Integer; const IsChroma: Boolean): Boolean;
    function DecodeFrame(const Start, Size: Integer): Boolean;
    procedure UpdateImage;
  protected
    procedure Rewind; override;
  public
    destructor Destroy; override;
    { Load from a stream / the d3fs file system. False when it isn't a
      Bink 1 video this decoder reads (or has no frames). }
    function LoadFromStream(const S: TStream): Boolean;
    function LoadFromVfs(const Path: String): Boolean;
    function NextFrame: Boolean; override;
    function FrameRate: Single; override;
    function Image: TRGBAlphaImage; override;
    property Revision: Char read FRevision;
    property AudioTracks: Integer read FAudioTracks;
  end;

implementation

uses
  Math,
  CastleVectors,
  Doom3Files;

{$I doom3bink_tables.inc}

const
  SrcBlockTypes = 0;
  SrcSubBlockTypes = 1;
  SrcColors = 2;
  SrcPattern = 3;
  SrcXOff = 4;
  SrcYOff = 5;
  SrcIntraDc = 6;
  SrcInterDc = 7;
  SrcRun = 8;

  SkipBlock = 0;
  ScaledBlock = 1;
  MotionBlock = 2;
  RunBlock = 3;
  ResidueBlock = 4;
  IntraBlock = 5;
  FillBlock = 6;
  InterBlock = 7;
  PatternBlock = 8;
  RawBlock = 9;

  BinkFlagAlpha = $00100000;
  RleLens: array [0..3] of Integer = (4, 8, 12, 32);
  DcStartBits = 11;

type
  { a tree's codes by their next 7 bits (read least significant first): the
    symbol and the code's length }
  THuffTable = array [0..127] of record
    Sym, Len: Byte;
  end;

var
  HuffTables: array [0..15] of THuffTable;
  HuffMaxLen: array [0..15] of Integer;
  HuffReady: Boolean;

procedure InitHuffTables;
var
  T, S, K, Len, Code: Integer;
begin
  if HuffReady then
    Exit;
  for T := 0 to 15 do
  begin
    HuffMaxLen[T] := BinkTreeLens[T][15];
    for S := 0 to 15 do
    begin
      Len := BinkTreeLens[T][S];
      Code := BinkTreeBits[T][S];
      for K := 0 to (1 shl (HuffMaxLen[T] - Len)) - 1 do
      begin
        HuffTables[T][Code or (K shl Len)].Sym := S;
        HuffTables[T][Code or (K shl Len)].Len := Len;
      end;
    end;
  end;
  HuffReady := True;
end;

function Log2Floor(const X: Integer): Integer;
var
  V: Integer;
begin
  Result := 0;
  V := X;
  while V > 1 do
  begin
    V := V shr 1;
    Inc(Result);
  end;
end;

function ReadLe32(const Data: TBytes; const At: Integer): Cardinal;
begin
  Result := Data[At] or (Cardinal(Data[At + 1]) shl 8) or
    (Cardinal(Data[At + 2]) shl 16) or (Cardinal(Data[At + 3]) shl 24);
end;

{ TD3BinkVideo: bits ---------------------------------------------------------- }

function TD3BinkVideo.Peek(const N: Integer): Cardinal;
var
  B: Int64;
  Q: QWord;
begin
  { FData has 8 bytes of zeros after the file }
  B := FBitPos shr 3;
  if B + 8 > Length(FData) then
    Exit(0);
  Q := PQWord(@FData[B])^;
  {$ifdef ENDIAN_BIG} Q := SwapEndian(Q); {$endif}
  Result := Cardinal((Q shr (FBitPos and 7)) and ((QWord(1) shl N) - 1));
end;

function TD3BinkVideo.GetBits(const N: Integer): Cardinal;
begin
  if N = 0 then
    Exit(0);
  Result := Peek(N);
  Inc(FBitPos, N);
end;

function TD3BinkVideo.GetBit: Integer;
begin
  Result := Integer(Peek(1));
  Inc(FBitPos);
end;

function TD3BinkVideo.BitsLeft: Int64;
begin
  Result := FBitEnd - FBitPos;
end;

function TD3BinkVideo.GetHuff(const Tree: TBinkTree): Integer;
var
  E: Integer;
begin
  E := Peek(HuffMaxLen[Tree.Num]);
  Inc(FBitPos, HuffTables[Tree.Num][E].Len);
  Result := Tree.Syms[HuffTables[Tree.Num][E].Sym];
end;

{ TD3BinkVideo: bundles ------------------------------------------------------- }

procedure TD3BinkVideo.ReadTree(out Tree: TBinkTree);
var
  Tmp1, Tmp2: array [0..15] of Byte;
  I, T, Len, Size: Integer;
  InIs1: Boolean;

  { two sorted runs of Size symbols merged by bits (Src: Tmp1 or Tmp2) }
  procedure Merge(const Dst, Src: PByte; Size: Integer);
  var
    S1, S2, D: PByte;
    Size2: Integer;
  begin
    S1 := Src;
    S2 := Src + Size;
    D := Dst;
    Size2 := Size;
    repeat
      if GetBit = 0 then
      begin
        D^ := S1^;
        Inc(D);
        Inc(S1);
        Dec(Size);
      end else
      begin
        D^ := S2^;
        Inc(D);
        Inc(S2);
        Dec(Size2);
      end;
    until (Size = 0) or (Size2 = 0);
    while Size > 0 do
    begin
      D^ := S1^;
      Inc(D);
      Inc(S1);
      Dec(Size);
    end;
    while Size2 > 0 do
    begin
      D^ := S2^;
      Inc(D);
      Inc(S2);
      Dec(Size2);
    end;
  end;

begin
  Tree.Num := GetBits(4);
  if Tree.Num = 0 then
  begin
    for I := 0 to 15 do
      Tree.Syms[I] := I;
    Exit;
  end;
  if GetBit <> 0 then
  begin
    FillChar(Tmp1, SizeOf(Tmp1), 0);
    Len := GetBits(3);
    for I := 0 to Len do
    begin
      Tree.Syms[I] := GetBits(4);
      Tmp1[Tree.Syms[I]] := 1;
    end;
    I := 0;
    while (I < 16) and (Len < 15) do
    begin
      if Tmp1[I] = 0 then
      begin
        Inc(Len);
        Tree.Syms[Len] := I;
      end;
      Inc(I);
    end;
  end else
  begin
    Len := GetBits(2);
    for I := 0 to 15 do
      Tmp1[I] := I;
    InIs1 := True;
    for I := 0 to Len do
    begin
      Size := 1 shl I;
      T := 0;
      while T < 16 do
      begin
        if InIs1 then
          Merge(@Tmp2[T], @Tmp1[T], Size)
        else
          Merge(@Tmp1[T], @Tmp2[T], Size);
        Inc(T, Size shl 1);
      end;
      InIs1 := not InIs1;
    end;
    if InIs1 then
      Move(Tmp1, Tree.Syms, 16)
    else
      Move(Tmp2, Tree.Syms, 16);
  end;
end;

procedure TD3BinkVideo.ReadBundle(const Num: Integer);
var
  I: Integer;
begin
  if Num = SrcColors then
  begin
    for I := 0 to 15 do
      ReadTree(FColHigh[I]);
    FColLast := 0;
  end;
  if (Num <> SrcIntraDc) and (Num <> SrcInterDc) then
    ReadTree(FBundles[Num].Tree);
  FBundles[Num].CurDec := 0;
  FBundles[Num].CurPtr := 0;
end;

{ The entry count of a row's values; False when nothing is to be read (the
  plane's values are all read, or the last row's aren't used up). }
function TD3BinkVideo.CheckReadVal(const Num: Integer; out T: Integer): Boolean;
begin
  Result := False;
  T := 0;
  if (FBundles[Num].CurDec < 0) or (FBundles[Num].CurDec > FBundles[Num].CurPtr) then
    Exit;
  T := GetBits(FBundles[Num].Len);
  if T = 0 then
  begin
    FBundles[Num].CurDec := -1;
    Exit;
  end;
  Result := True;
end;

function TD3BinkVideo.ReadRuns: Boolean;
var
  T, V, DecEnd: Integer;
begin
  Result := True;
  if not CheckReadVal(SrcRun, T) then
    Exit;
  with FBundles[SrcRun] do
  begin
    DecEnd := CurDec + T;
    if (DecEnd > Length(Data)) or (BitsLeft < 1) then
      Exit(False);
    if GetBit <> 0 then
    begin
      V := GetBits(4);
      while CurDec < DecEnd do
      begin
        Data[CurDec] := V;
        Inc(CurDec);
      end;
    end else
      while CurDec < DecEnd do
      begin
        Data[CurDec] := GetHuff(Tree);
        Inc(CurDec);
      end;
  end;
end;

function TD3BinkVideo.ReadMotionValues(const Num: Integer): Boolean;
var
  T, V, DecEnd: Integer;
begin
  Result := True;
  if not CheckReadVal(Num, T) then
    Exit;
  with FBundles[Num] do
  begin
    DecEnd := CurDec + T;
    if (DecEnd > Length(Data)) or (BitsLeft < 1) then
      Exit(False);
    if GetBit <> 0 then
    begin
      V := GetBits(4);
      if (V <> 0) and (GetBit <> 0) then
        V := -V;
      while CurDec < DecEnd do
      begin
        Data[CurDec] := V;
        Inc(CurDec);
      end;
    end else
      while CurDec < DecEnd do
      begin
        V := GetHuff(Tree);
        if (V <> 0) and (GetBit <> 0) then
          V := -V;
        Data[CurDec] := V;
        Inc(CurDec);
      end;
  end;
end;

function TD3BinkVideo.ReadBlockTypes(const Num: Integer): Boolean;
var
  T, V, Last, Run, DecEnd: Integer;
begin
  Result := True;
  if not CheckReadVal(Num, T) then
    Exit;
  if FRevision = 'k' then
  begin
    T := T xor $BB;
    if T = 0 then
    begin
      FBundles[Num].CurDec := -1;
      Exit;
    end;
  end;
  Last := 0;
  with FBundles[Num] do
  begin
    DecEnd := CurDec + T;
    if (DecEnd > Length(Data)) or (BitsLeft < 1) then
      Exit(False);
    if GetBit <> 0 then
    begin
      V := GetBits(4);
      while CurDec < DecEnd do
      begin
        Data[CurDec] := V;
        Inc(CurDec);
      end;
    end else
      while CurDec < DecEnd do
      begin
        V := GetHuff(Tree);
        if V < 12 then
        begin
          Last := V;
          Data[CurDec] := V;
          Inc(CurDec);
        end else
        begin
          Run := RleLens[V - 12];
          if DecEnd - CurDec < Run then
            Exit(False);
          while Run > 0 do
          begin
            Data[CurDec] := Last;
            Inc(CurDec);
            Dec(Run);
          end;
        end;
      end;
  end;
end;

function TD3BinkVideo.ReadPatterns: Boolean;
var
  T, V, DecEnd: Integer;
begin
  Result := True;
  if not CheckReadVal(SrcPattern, T) then
    Exit;
  with FBundles[SrcPattern] do
  begin
    DecEnd := CurDec + T;
    if DecEnd > Length(Data) then
      Exit(False);
    while CurDec < DecEnd do
    begin
      if BitsLeft < 2 then
        Exit(False);
      V := GetHuff(Tree);
      V := V or (GetHuff(Tree) shl 4);
      Data[CurDec] := V;
      Inc(CurDec);
    end;
  end;
end;

function TD3BinkVideo.ReadColors: Boolean;
var
  T, V, Sign, DecEnd: Integer;

  function OneColor: Integer;
  begin
    FColLast := GetHuff(FColHigh[FColLast]);
    Result := (FColLast shl 4) or GetHuff(FBundles[SrcColors].Tree);
    if FRevision < 'i' then
    begin
      { a signed byte before revision "i" }
      if Result >= 128 then
        Sign := -1
      else
        Sign := 0;
      Result := (((Result and $7F) xor Sign) - Sign) + $80;
      Result := Result and $FF;
    end;
  end;

begin
  Result := True;
  if not CheckReadVal(SrcColors, T) then
    Exit;
  with FBundles[SrcColors] do
  begin
    DecEnd := CurDec + T;
    if (DecEnd > Length(Data)) or (BitsLeft < 1) then
      Exit(False);
    if GetBit <> 0 then
    begin
      V := OneColor;
      while CurDec < DecEnd do
      begin
        Data[CurDec] := V;
        Inc(CurDec);
      end;
    end else
      while CurDec < DecEnd do
      begin
        if BitsLeft < 2 then
          Exit(False);
        Data[CurDec] := OneColor;
        Inc(CurDec);
      end;
  end;
end;

function TD3BinkVideo.ReadDcs(const Num, StartBits: Integer; const HasSign: Boolean): Boolean;
var
  Count, I, J, Len2, BSize, V, V2: Integer;
begin
  Result := True;
  if not CheckReadVal(Num, Count) then
    Exit;
  with FBundles[Num] do
  begin
    if BitsLeft < StartBits - Ord(HasSign) then
      Exit(False);
    V := GetBits(StartBits - Ord(HasSign));
    if (V <> 0) and HasSign and (GetBit <> 0) then
      V := -V;
    if CurDec + 1 > Length(Data) then
      Exit(False);
    Data[CurDec] := V;
    Inc(CurDec);
    Dec(Count);
    I := 0;
    while I < Count do
    begin
      Len2 := Min(Count - I, 8);
      if CurDec + Len2 > Length(Data) then
        Exit(False);
      BSize := GetBits(4);
      if BSize <> 0 then
        for J := 0 to Len2 - 1 do
        begin
          V2 := GetBits(BSize);
          if (V2 <> 0) and (GetBit <> 0) then
            V2 := -V2;
          V := V + V2;
          Data[CurDec] := V;
          Inc(CurDec);
          if (V < -32768) or (V > 32767) then
            Exit(False);
        end
      else
        for J := 0 to Len2 - 1 do
        begin
          Data[CurDec] := V;
          Inc(CurDec);
        end;
      Inc(I, 8);
    end;
  end;
end;

function TD3BinkVideo.GetValue(const Num: Integer): Integer;
begin
  with FBundles[Num] do
  begin
    if CurPtr < Length(Data) then
      Result := Data[CurPtr]
    else
      Result := 0;
    Inc(CurPtr);
  end;
end;

{ TD3BinkVideo: blocks -------------------------------------------------------- }

function TD3BinkVideo.ReadDctCoeffs(var Block: array of Int32; out CoefCount: Integer;
  var CoefIdx: array of Integer): Integer;
var
  CoefList, ModeList: array [0..127] of Integer;
  I, T, Bits, CCoef, Mode, ListStart, ListEnd, ListPos: Integer;

  procedure Add(const C, M: Integer);
  begin
    CoefList[ListEnd] := C;
    ModeList[ListEnd] := M;
    Inc(ListEnd);
  end;

  function Coef: Integer;
  begin
    if Bits = 0 then
      Result := 1 - (GetBit shl 1)
    else
    begin
      Result := Integer(GetBits(Bits)) or (1 shl Bits);
      if GetBit <> 0 then
        Result := -Result;
    end;
  end;

begin
  CoefCount := 0;
  Result := -1;
  if BitsLeft < 4 then
    Exit;
  ListStart := 64;
  ListEnd := 64;
  Add(4, 0);
  Add(24, 0);
  Add(44, 0);
  Add(1, 3);
  Add(2, 3);
  Add(3, 3);
  Bits := Integer(GetBits(4)) - 1;
  while Bits >= 0 do
  begin
    ListPos := ListStart;
    while ListPos < ListEnd do
    begin
      if ((ModeList[ListPos] or CoefList[ListPos]) = 0) or (GetBit = 0) then
      begin
        Inc(ListPos);
        Continue;
      end;
      CCoef := CoefList[ListPos];
      Mode := ModeList[ListPos];
      case Mode of
        0, 2:
          begin
            if Mode = 0 then
            begin
              CoefList[ListPos] := CCoef + 4;
              ModeList[ListPos] := 1;
            end else
            begin
              CoefList[ListPos] := 0;
              ModeList[ListPos] := 0;
              Inc(ListPos);
            end;
            for I := 0 to 3 do
            begin
              if GetBit <> 0 then
              begin
                Dec(ListStart);
                CoefList[ListStart] := CCoef;
                ModeList[ListStart] := 3;
              end else
              begin
                T := Coef;
                Block[BinkScan[CCoef]] := T;
                CoefIdx[CoefCount] := CCoef;
                Inc(CoefCount);
              end;
              Inc(CCoef);
            end;
          end;
        1:
          begin
            ModeList[ListPos] := 2;
            for I := 0 to 2 do
            begin
              Inc(CCoef, 4);
              Add(CCoef, 2);
            end;
          end;
        3:
          begin
            T := Coef;
            Block[BinkScan[CCoef]] := T;
            CoefIdx[CoefCount] := CCoef;
            Inc(CoefCount);
            CoefList[ListPos] := 0;
            ModeList[ListPos] := 0;
            Inc(ListPos);
          end;
      end;
    end;
    Dec(Bits);
  end;
  Result := GetBits(4);
end;

procedure Unquantize(var Block: array of Int32; const Quant: array of Int32;
  const CoefCount: Integer; const CoefIdx: array of Integer);
var
  I, Idx: Integer;
begin
  Block[0] := SarLongint(Int32(Cardinal(Block[0]) * Cardinal(Quant[0])), 11);
  for I := 0 to CoefCount - 1 do
  begin
    Idx := CoefIdx[I];
    Block[BinkScan[Idx]] := SarLongint(Int32(Cardinal(Block[BinkScan[Idx]]) * Cardinal(Quant[Idx])), 11);
  end;
end;

procedure TD3BinkVideo.ReadResidue(var Block: array of SmallInt; MasksCount: Integer);
var
  CoefList, ModeList: array [0..127] of Integer;
  NzCoeff: array [0..63] of Integer;
  NzCount, I, Mask, CCoef, Mode, ListStart, ListEnd, ListPos: Integer;

  procedure Add(const C, M: Integer);
  begin
    CoefList[ListEnd] := C;
    ModeList[ListEnd] := M;
    Inc(ListEnd);
  end;

  { a new coefficient of the mask's size; False when the masks are used up }
  function Put(const C: Integer): Boolean;
  begin
    NzCoeff[NzCount] := BinkScan[C];
    Inc(NzCount);
    if GetBit <> 0 then
      Block[BinkScan[C]] := -Mask
    else
      Block[BinkScan[C]] := Mask;
    Dec(MasksCount);
    Result := MasksCount >= 0;
  end;

begin
  NzCount := 0;
  ListStart := 64;
  ListEnd := 64;
  Add(4, 0);
  Add(24, 0);
  Add(44, 0);
  Add(0, 2);
  Mask := 1 shl GetBits(3);
  while Mask <> 0 do
  begin
    for I := 0 to NzCount - 1 do
    begin
      if GetBit = 0 then
        Continue;
      if Block[NzCoeff[I]] < 0 then
        Block[NzCoeff[I]] := Block[NzCoeff[I]] - Mask
      else
        Block[NzCoeff[I]] := Block[NzCoeff[I]] + Mask;
      Dec(MasksCount);
      if MasksCount < 0 then
        Exit;
    end;
    ListPos := ListStart;
    while ListPos < ListEnd do
    begin
      if ((CoefList[ListPos] or ModeList[ListPos]) = 0) or (GetBit = 0) then
      begin
        Inc(ListPos);
        Continue;
      end;
      CCoef := CoefList[ListPos];
      Mode := ModeList[ListPos];
      case Mode of
        0, 2:
          begin
            if Mode = 0 then
            begin
              CoefList[ListPos] := CCoef + 4;
              ModeList[ListPos] := 1;
            end else
            begin
              CoefList[ListPos] := 0;
              ModeList[ListPos] := 0;
              Inc(ListPos);
            end;
            for I := 0 to 3 do
            begin
              if GetBit <> 0 then
              begin
                Dec(ListStart);
                CoefList[ListStart] := CCoef;
                ModeList[ListStart] := 3;
              end else
              if not Put(CCoef) then
                Exit;
              Inc(CCoef);
            end;
          end;
        1:
          begin
            ModeList[ListPos] := 2;
            for I := 0 to 2 do
            begin
              Inc(CCoef, 4);
              Add(CCoef, 2);
            end;
          end;
        3:
          begin
            if not Put(CCoef) then
              Exit;
            CoefList[ListPos] := 0;
            ModeList[ListPos] := 0;
            Inc(ListPos);
          end;
      end;
    end;
    Mask := Mask shr 1;
  end;
end;

{ Bink's IDCT (binkdsp.c): columns, then rows rounded by 8 bits. }

const
  A1 = 2896;
  A2 = 2217;
  A3 = 3784;
  A4 = -5352;

function Mul(const X, Y: Integer): Integer; inline;
begin
  Result := SarLongint(Int32(Cardinal(X) * Cardinal(Y)), 11);
end;

type
  TIdctOut = array [0..7] of Integer;

procedure IdctTransform(const S0, S1, S2, S3, S4, S5, S6, S7: Integer; out D: TIdctOut);
var
  A0_, A1_, A2_, A3_, A4_, A5_, A6_, A7_, B0, B1, B2, B3, B4: Integer;
begin
  A0_ := S0 + S4;
  A1_ := S0 - S4;
  A2_ := S2 + S6;
  A3_ := Mul(A1, S2 - S6);
  A4_ := S5 + S3;
  A5_ := S5 - S3;
  A6_ := S1 + S7;
  A7_ := S1 - S7;
  B0 := A4_ + A6_;
  B1 := Mul(A3, A5_ + A7_);
  B2 := Mul(A4, A5_) - B0 + B1;
  B3 := Mul(A1, A6_ - A4_) - B2;
  B4 := Mul(A2, A7_) + B3 - B1;
  D[0] := A0_ + A2_ + B0;
  D[1] := A1_ + A3_ - A2_ + B2;
  D[2] := A1_ - A3_ + A2_ + B3;
  D[3] := A0_ - A2_ - B4;
  D[4] := A0_ - A2_ + B4;
  D[5] := A1_ - A3_ + A2_ - B3;
  D[6] := A1_ + A3_ - A2_ - B2;
  D[7] := A0_ + A2_ - B0;
end;

{ The IDCT of Block into Res (8x8, the rows rounded). }
procedure BinkIdct(const Block: array of Int32; out Res: array of Integer);
var
  Temp: array [0..63] of Integer;
  D: TIdctOut;
  I, J: Integer;
begin
  for I := 0 to 7 do
  begin
    if (Block[8 + I] or Block[16 + I] or Block[24 + I] or Block[32 + I] or
        Block[40 + I] or Block[48 + I] or Block[56 + I]) = 0 then
    begin
      for J := 0 to 7 do
        Temp[J * 8 + I] := Block[I];
    end else
    begin
      IdctTransform(Block[I], Block[8 + I], Block[16 + I], Block[24 + I],
        Block[32 + I], Block[40 + I], Block[48 + I], Block[56 + I], D);
      for J := 0 to 7 do
        Temp[J * 8 + I] := D[J];
    end;
  end;
  for I := 0 to 7 do
  begin
    IdctTransform(Temp[8 * I], Temp[8 * I + 1], Temp[8 * I + 2], Temp[8 * I + 3],
      Temp[8 * I + 4], Temp[8 * I + 5], Temp[8 * I + 6], Temp[8 * I + 7], D);
    for J := 0 to 7 do
      Res[8 * I + J] := SarLongint(D[J] + $7F, 8);
  end;
end;

{ TD3BinkVideo: planes and frames --------------------------------------------- }

function TD3BinkVideo.DecodePlane(const PlaneIdx: Integer; const IsChroma: Boolean): Boolean;
var
  Dst, Prev: TBytes;
  Stride, Bw, Bh, PW, PH, Bx, By, Blk, I, J, V, Run, Q, CoefCount: Integer;
  DstAt, PrevAt, RefAt, RefEnd, X, Y, Fill: Integer;
  Col: array [0..1] of Integer;
  UBlock: array [0..63] of Byte;
  DctBlock: array [0..63] of Int32;
  Res: array [0..63] of Integer;
  Residue: array [0..63] of SmallInt;
  CoefIdx: array [0..63] of Integer;
  Coord: array [0..63] of Integer;
  Scan: Integer;
  ScanPos: Integer;

  procedure CopyBlock(const From: Integer);
  var
    R: Integer;
  begin
    for R := 0 to 7 do
      Move(Prev[From + R * Stride], Dst[DstAt + R * Stride], 8);
  end;

  { motion: the previous frame's block at the bundles' offset }
  function MotionCopy: Boolean;
  var
    XOff, YOff: Integer;
  begin
    XOff := GetValue(SrcXOff);
    YOff := GetValue(SrcYOff);
    RefAt := PrevAt + XOff + YOff * Stride;
    Result := (RefAt >= 0) and (RefAt <= RefEnd);
    if Result then
      CopyBlock(RefAt);
  end;

  { the 8x8 block UBlock scaled to the 16x16 one at DstAt }
  procedure ScaleBlock;
  var
    R, C: Integer;
  begin
    for R := 0 to 7 do
      for C := 0 to 7 do
      begin
        Dst[DstAt + (2 * R) * Stride + 2 * C] := UBlock[R * 8 + C];
        Dst[DstAt + (2 * R) * Stride + 2 * C + 1] := UBlock[R * 8 + C];
        Dst[DstAt + (2 * R + 1) * Stride + 2 * C] := UBlock[R * 8 + C];
        Dst[DstAt + (2 * R + 1) * Stride + 2 * C + 1] := UBlock[R * 8 + C];
      end;
  end;

  procedure FillDst(const Size, Value: Integer);
  var
    R: Integer;
  begin
    for R := 0 to Size - 1 do
      FillChar(Dst[DstAt + R * Stride], Size, Value);
  end;

  { runs of colors in the pattern's scan order: into UBlock (16x16) or
    the destination }
  function Runs(const ToUBlock: Boolean): Boolean;

    procedure Put(const Value: Integer);
    begin
      if ToUBlock then
        UBlock[BinkPatterns[Scan][ScanPos]] := Value
      else
        Dst[DstAt + Coord[BinkPatterns[Scan][ScanPos]]] := Value;
      Inc(ScanPos);
    end;

  var
    K: Integer;
  begin
    Result := False;
    if BitsLeft < 4 then
      Exit;
    Scan := GetBits(4);
    ScanPos := 0;
    I := 0;
    repeat
      Run := GetValue(SrcRun) + 1;
      Inc(I, Run);
      if I > 64 then
        Exit;
      if GetBit <> 0 then
      begin
        V := GetValue(SrcColors);
        for K := 0 to Run - 1 do
          Put(V);
      end else
        for K := 0 to Run - 1 do
          Put(GetValue(SrcColors));
    until I >= 63;
    if I = 63 then
      Put(GetValue(SrcColors));
    Result := True;
  end;

  function Intra(const Quant: Boolean): Boolean;
  begin
    FillChar(DctBlock, SizeOf(DctBlock), 0);
    if Quant then
      DctBlock[0] := GetValue(SrcIntraDc)
    else
      DctBlock[0] := GetValue(SrcInterDc);
    Q := ReadDctCoeffs(DctBlock, CoefCount, CoefIdx);
    Result := (Q >= 0) and (Q <= 15);
    if not Result then
      Exit;
    if Quant then
      Unquantize(DctBlock, BinkIntraQuant[Q], CoefCount, CoefIdx)
    else
      Unquantize(DctBlock, BinkInterQuant[Q], CoefCount, CoefIdx);
    BinkIdct(DctBlock, Res);
  end;

begin
  Result := False;
  Dst := FPlanes[FCur][PlaneIdx];
  Prev := FPlanes[1 - FCur][PlaneIdx];
  Stride := FStride[PlaneIdx];
  if IsChroma then
  begin
    Bw := (FWidth + 15) shr 4;
    Bh := (FHeight + 15) shr 4;
    PW := FWidth shr 1;
    PH := FHeight shr 1;
  end else
  begin
    Bw := (FWidth + 7) shr 3;
    Bh := (FHeight + 7) shr 3;
    PW := FWidth;
    PH := FHeight;
  end;

  if (FRevision = 'k') and (GetBit <> 0) then
  begin
    Fill := GetBits(8);
    for I := 0 to PH - 1 do
      FillChar(Dst[I * Stride], PW, Fill);
  end else
  begin
    { the lengths of the bundles' entry counts }
    X := (Max(PW, 8) + 7) and not 7;
    FBundles[SrcBlockTypes].Len := Log2Floor((X shr 3) + 511) + 1;
    FBundles[SrcSubBlockTypes].Len := Log2Floor((X shr 4) + 511) + 1;
    FBundles[SrcColors].Len := Log2Floor(Bw * 64 + 511) + 1;
    FBundles[SrcIntraDc].Len := Log2Floor((X shr 3) + 511) + 1;
    FBundles[SrcInterDc].Len := FBundles[SrcIntraDc].Len;
    FBundles[SrcXOff].Len := FBundles[SrcIntraDc].Len;
    FBundles[SrcYOff].Len := FBundles[SrcIntraDc].Len;
    FBundles[SrcPattern].Len := Log2Floor((Bw shl 3) + 511) + 1;
    FBundles[SrcRun].Len := Log2Floor(Bw * 48 + 511) + 1;
    for I := 0 to 8 do
      ReadBundle(I);
    RefEnd := (Bw - 1 + Stride * (Bh - 1)) * 8;
    for I := 0 to 63 do
      Coord[I] := (I and 7) + (I shr 3) * Stride;

    for By := 0 to Bh - 1 do
    begin
      if not (ReadBlockTypes(SrcBlockTypes) and ReadBlockTypes(SrcSubBlockTypes) and
              ReadColors and ReadPatterns and ReadMotionValues(SrcXOff) and
              ReadMotionValues(SrcYOff) and ReadDcs(SrcIntraDc, DcStartBits, False) and
              ReadDcs(SrcInterDc, DcStartBits, True) and ReadRuns) then
        Exit;
      DstAt := 8 * By * Stride;
      PrevAt := DstAt;
      Bx := 0;
      while Bx < Bw do
      begin
        Blk := GetValue(SrcBlockTypes);
        { a 16x16 block's other quarters }
        if (((By and 1) <> 0) or ((Bx and 1) <> 0)) and (Blk = ScaledBlock) then
        begin
          Inc(Bx, 2);
          Inc(DstAt, 16);
          Inc(PrevAt, 16);
          Continue;
        end;
        case Blk of
          SkipBlock:
            CopyBlock(PrevAt);
          ScaledBlock:
            begin
              Blk := GetValue(SrcSubBlockTypes);
              case Blk of
                RunBlock:
                  if not Runs(True) then
                    Exit;
                IntraBlock:
                  begin
                    if not Intra(True) then
                      Exit;
                    for I := 0 to 63 do
                      UBlock[I] := Byte(Res[I] and $FF);
                  end;
                FillBlock:
                  FillDst(16, GetValue(SrcColors));
                PatternBlock:
                  begin
                    Col[0] := GetValue(SrcColors);
                    Col[1] := GetValue(SrcColors);
                    for J := 0 to 7 do
                    begin
                      V := GetValue(SrcPattern);
                      for I := 0 to 7 do
                      begin
                        UBlock[I + J * 8] := Col[V and 1];
                        V := V shr 1;
                      end;
                    end;
                  end;
                RawBlock:
                  for J := 0 to 7 do
                    for I := 0 to 7 do
                      UBlock[I + J * 8] := GetValue(SrcColors);
                else
                  Exit;
              end;
              if Blk <> FillBlock then
                ScaleBlock;
              Inc(Bx);
              Inc(DstAt, 8);
              Inc(PrevAt, 8);
            end;
          MotionBlock:
            if not MotionCopy then
              Exit;
          RunBlock:
            if not Runs(False) then
              Exit;
          ResidueBlock:
            begin
              if not MotionCopy then
                Exit;
              FillChar(Residue, SizeOf(Residue), 0);
              V := GetBits(7);
              ReadResidue(Residue, V);
              for Y := 0 to 7 do
                for X := 0 to 7 do
                  Dst[DstAt + Y * Stride + X] := Byte((Dst[DstAt + Y * Stride + X] + Residue[Y * 8 + X]) and $FF);
            end;
          IntraBlock:
            begin
              if not Intra(True) then
                Exit;
              for Y := 0 to 7 do
                for X := 0 to 7 do
                  Dst[DstAt + Y * Stride + X] := Byte(Res[Y * 8 + X] and $FF);
            end;
          FillBlock:
            FillDst(8, GetValue(SrcColors));
          InterBlock:
            begin
              if not MotionCopy then
                Exit;
              if not Intra(False) then
                Exit;
              for Y := 0 to 7 do
                for X := 0 to 7 do
                  Dst[DstAt + Y * Stride + X] := Byte((Dst[DstAt + Y * Stride + X] + Res[Y * 8 + X]) and $FF);
            end;
          PatternBlock:
            begin
              Col[0] := GetValue(SrcColors);
              Col[1] := GetValue(SrcColors);
              for I := 0 to 7 do
              begin
                V := GetValue(SrcPattern);
                for J := 0 to 7 do
                begin
                  Dst[DstAt + I * Stride + J] := Col[V and 1];
                  V := V shr 1;
                end;
              end;
            end;
          RawBlock:
            for I := 0 to 7 do
              for J := 0 to 7 do
                Dst[DstAt + I * Stride + J] := GetValue(SrcColors);
          else
            Exit;
        end;
        Inc(Bx);
        Inc(DstAt, 8);
        Inc(PrevAt, 8);
      end;
    end;
  end;
  { the next plane starts at a 32 bit boundary }
  if (FBitPos and 31) <> 0 then
    Inc(FBitPos, 32 - (FBitPos and 31));
  Result := True;
end;

function TD3BinkVideo.DecodeFrame(const Start, Size: Integer): Boolean;
var
  Plane, PlaneIdx: Integer;
begin
  Result := False;
  FBitPos := Int64(Start) * 8;
  FBitEnd := Int64(Start + Size) * 8;
  if FHasAlpha then
  begin
    if FRevision >= 'i' then
      Inc(FBitPos, 32);
    if not DecodePlane(3, False) then
      Exit;
  end;
  if FRevision >= 'i' then
    Inc(FBitPos, 32);
  for Plane := 0 to 2 do
  begin
    if (Plane = 0) or not FSwapPlanes then
      PlaneIdx := Plane
    else
      PlaneIdx := Plane xor 3;
    if not DecodePlane(PlaneIdx, Plane > 0) then
      Exit;
    if BitsLeft <= 0 then
      Break;
  end;
  Result := True;
end;

{ TD3BinkVideo ---------------------------------------------------------------- }

destructor TD3BinkVideo.Destroy;
begin
  FreeAndNil(FImage);
  inherited Destroy;
end;

function TD3BinkVideo.LoadFromStream(const S: TStream): Boolean;
var
  Size, FpsNum, FpsDen, Blocks, I, At, P: Integer;
  Tag: Cardinal;
  W, H: Integer;
begin
  Result := False;
  InitHuffTables;
  Size := S.Size - S.Position;
  if Size < 44 then
    Exit;
  SetLength(FData, Size + 8);
  S.ReadBuffer(FData[0], Size);
  FillChar(FData[Size], 8, 0);
  Tag := ReadLe32(FData, 0);
  { "BIK" and the revision; Bink 2 ("KB2") and the old "b" aren't read }
  if (Tag and $FFFFFF) <> $4B4942 then
    Exit;
  FRevision := Chr(Tag shr 24);
  if (FRevision < 'c') or (FRevision > 'k') then
    Exit;
  FFrameCount := ReadLe32(FData, 8);
  W := ReadLe32(FData, 20);
  H := ReadLe32(FData, 24);
  FpsNum := ReadLe32(FData, 28);
  FpsDen := ReadLe32(FData, 32);
  FHasAlpha := (ReadLe32(FData, 36) and BinkFlagAlpha) <> 0;
  FAudioTracks := ReadLe32(FData, 40);
  if (FFrameCount <= 0) or (FFrameCount > 1000000) or (W <= 0) or (H <= 0) or
     (W > 4096) or (H > 4096) or (FpsNum <= 0) or (FpsDen <= 0) or
     (FAudioTracks < 0) or (FAudioTracks > 256) then
    Exit;
  FWidth := W;
  FHeight := H;
  FFrameRate := FpsNum / FpsDen;
  FSwapPlanes := FRevision >= 'h';
  At := 44;
  if FRevision = 'k' then
    Inc(At, 4);
  { the audio tracks: decoded sizes, rates and flags, ids }
  Inc(At, 12 * FAudioTracks);
  if At + 4 * FFrameCount > Size then
    Exit;
  SetLength(FIndex, FFrameCount + 1);
  for I := 0 to FFrameCount - 1 do
    FIndex[I] := ReadLe32(FData, At + 4 * I);
  FIndex[FFrameCount] := Min(Size, ReadLe32(FData, 4) + 8);
  for I := 0 to FFrameCount - 1 do
    if ((FIndex[I + 1] and not 1) <= (FIndex[I] and not 1)) or
       ((FIndex[I + 1] and not 1) > Cardinal(Size)) then
      Exit;

  { the planes, with room for 16x16 blocks at their edges }
  for P := 0 to 3 do
  begin
    if P = 0 then
    begin
      FStride[P] := ((((W + 7) shr 3) * 8 + 15) and not 15) + 16;
      FRows[P] := ((((H + 7) shr 3) * 8 + 15) and not 15) + 16;
    end else
    if P = 3 then
    begin
      FStride[P] := FStride[0];
      FRows[P] := FRows[0];
    end else
    begin
      FStride[P] := ((((W + 15) shr 4) * 8 + 15) and not 15) + 16;
      FRows[P] := ((((H + 15) shr 4) * 8 + 15) and not 15) + 16;
    end;
    for I := 0 to 1 do
      if (P < 3) or FHasAlpha then
        SetLength(FPlanes[I][P], FStride[P] * FRows[P]);
  end;
  Blocks := ((W + 7) shr 3) * ((H + 7) shr 3);
  for I := 0 to 8 do
    SetLength(FBundles[I].Data, Blocks * 64);
  Rewind;
  Result := True;
end;

function TD3BinkVideo.LoadFromVfs(const Path: String): Boolean;
var
  S: TStream;
begin
  Result := False;
  if not D3Fs.FileExists(Path) then
    Exit;
  S := D3Fs.OpenFile(Path);
  if S = nil then
    Exit;
  try
    Result := LoadFromStream(S);
  finally
    S.Free;
  end;
end;

procedure TD3BinkVideo.Rewind;
var
  I, P: Integer;
begin
  for I := 0 to 1 do
    for P := 0 to 3 do
      if Length(FPlanes[I][P]) > 0 then
      begin
        if (P = 1) or (P = 2) then
          FillChar(FPlanes[I][P][0], Length(FPlanes[I][P]), 128)
        else
          FillChar(FPlanes[I][P][0], Length(FPlanes[I][P]), 0);
      end;
  FCur := 0;
  FFrame := -1;
  FImageFrame := -2;
  FFailed := False;
end;

function TD3BinkVideo.NextFrame: Boolean;
var
  Start, Size, T, Audio: Integer;
begin
  Result := False;
  if FFrame + 1 >= FFrameCount then
    Exit;
  Start := FIndex[FFrame + 1] and not 1;
  Size := Integer(FIndex[FFrame + 2] and not 1) - Start;
  { the audio tracks' packets first }
  for T := 0 to FAudioTracks - 1 do
  begin
    if Size < 4 then
      Exit;
    Audio := ReadLe32(FData, Start);
    if Int64(Audio) + 4 > Size then
      Exit;
    Inc(Start, 4 + Audio);
    Dec(Size, 4 + Audio);
  end;
  { the new frame goes to the other buffer; blocks copy from this one }
  FCur := 1 - FCur;
  if not DecodeFrame(Start, Size) then
  begin
    if not FFailed then
      FFailed := True;
  end;
  Inc(FFrame);
  Result := True;
end;

function TD3BinkVideo.FrameRate: Single;
begin
  Result := FFrameRate;
end;

procedure TD3BinkVideo.UpdateImage;
var
  X, Y, C, D, E, R, G, B, YS, CS: Integer;
  YP, UP, VP: TBytes;
  Px: PVector4Byte;
begin
  if FImage = nil then
    FImage := TRGBAlphaImage.Create(FWidth, FHeight);
  YP := FPlanes[FCur][0];
  UP := FPlanes[FCur][1];
  VP := FPlanes[FCur][2];
  YS := FStride[0];
  CS := FStride[1];
  for Y := 0 to FHeight - 1 do
  begin
    { CGE images are bottom to top }
    Px := FImage.PixelPtr(0, FHeight - 1 - Y);
    for X := 0 to FWidth - 1 do
    begin
      { BT.601, video range (16..235) }
      C := 298 * (YP[Y * YS + X] - 16);
      D := UP[(Y shr 1) * CS + (X shr 1)] - 128;
      E := VP[(Y shr 1) * CS + (X shr 1)] - 128;
      R := (C + 409 * E + 128) div 256;
      G := (C - 100 * D - 208 * E + 128) div 256;
      B := (C + 516 * D + 128) div 256;
      Px^.X := EnsureRange(R, 0, 255);
      Px^.Y := EnsureRange(G, 0, 255);
      Px^.Z := EnsureRange(B, 0, 255);
      if FHasAlpha then
        Px^.W := FPlanes[FCur][3][Y * YS + X]
      else
        Px^.W := 255;
      Inc(Px);
    end;
  end;
  FImageFrame := FFrame;
end;

function TD3BinkVideo.Image: TRGBAlphaImage;
begin
  if FFrame < 0 then
    NextFrame;
  if FImageFrame <> FFrame then
    UpdateImage;
  Result := FImage;
end;

end.
