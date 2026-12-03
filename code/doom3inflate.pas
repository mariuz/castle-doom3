{
  Copyright 2026 Castle Doom 3 developers.

  This file is part of Castle Doom 3.

  Castle Doom 3 is free software; see the file LICENSE,
  included in this distribution, for details about the copyright.
}

{ Raw DEFLATE (RFC 1951) decoder for the PK4 entries: their compressed
  data and their uncompressed size are both known, so the whole entry is
  decoded in one call, straight from the memory mapped archive into the
  destination buffer. Table driven like zlib's inflate_fast: a code of up
  to TableBits bits is found by one lookup, longer ones (rare) by
  walking the canonical code counts (like zlib's puff). Pure Pascal: no C
  library or binding (CGE's zlib binding had the wrong z_stream layout on
  64-bit), the same on every platform. }
unit Doom3Inflate;

{$mode objfpc}{$H+}

interface

uses
  SysUtils;

type
  EDoom3Inflate = class(Exception);

{ Decode the raw deflate data Src (SrcSize bytes, no zlib or gzip header)
  into Dest, which must be exactly DestSize bytes long: the data's
  uncompressed size. Raises EDoom3Inflate on damaged data, or when the
  data decodes to another size. }
procedure InflateRawData(const Src: PByte; const SrcSize: PtrInt;
  const Dest: PByte; const DestSize: PtrInt);

implementation

{$R-}{$Q-}
{$pointermath on}

const
  MaxBits = 15;
  { lookup bits of the literal / length and the distance tables }
  LitTableBits = 11;
  DistTableBits = 9;

  LenBase: array [0..28] of Word = (3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17,
    19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258);
  LenExtra: array [0..28] of Byte = (0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1,
    2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0);
  DistBase: array [0..29] of Word = (1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33,
    49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097,
    6145, 8193, 12289, 16385, 24577);
  DistExtra: array [0..29] of Byte = (0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4,
    5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13);
  { the order of the code length code lengths in a dynamic block }
  CodeLenOrder: array [0..18] of Byte = (16, 17, 18, 0, 8, 7, 9, 6, 10, 5,
    11, 4, 12, 3, 13, 2, 14, 1, 15);

type
  { A Huffman code: Lookup[next TableBits bits] is (symbol shl 4) or the
    code's length, 0 for codes longer than TableBits (decoded from Count
    and Symbol). }
  THuffman = record
    TableBits: Integer;
    Lookup: array [0..(1 shl LitTableBits) - 1] of LongWord;
    Count: array [0..MaxBits] of Word;
    Symbol: array [0..287] of Word;
  end;

  TInflater = record
    Src, SrcEnd: PByte;
    { the next input byte not in BitBuf yet }
    InPos: PByte;
    { input bytes past the end fed as zeros (too many: damaged data) }
    Overrun: Integer;
    BitBuf: QWord;
    BitCount: Integer;
    Dest, Out, DestEnd: PByte;
    Lit, Dist: THuffman;
  end;

procedure Fail(const Msg: String);
begin
  raise EDoom3Inflate.Create('Inflate: ' + Msg);
end;

{ Fill BitBuf to at least 57 bits. }
procedure Refill(var S: TInflater); inline;
begin
  while S.BitCount <= 56 do
  begin
    if S.InPos < S.SrcEnd then
    begin
      S.BitBuf := S.BitBuf or (QWord(S.InPos^) shl S.BitCount);
      Inc(S.InPos);
    end else
      Inc(S.Overrun);
    Inc(S.BitCount, 8);
  end;
end;

function Bits(var S: TInflater; const N: Integer): LongWord; inline;
begin
  if S.BitCount < N then
    Refill(S);
  Result := LongWord(S.BitBuf) and ((LongWord(1) shl N) - 1);
  S.BitBuf := S.BitBuf shr N;
  Dec(S.BitCount, N);
end;

{ Make the code of Lengths[0..N-1] (0: the symbol has no code). An
  incomplete code is allowed (a distance code of one symbol), an
  oversubscribed one is not. }
procedure BuildHuffman(var H: THuffman; const Lengths: PByte; const N, TableBits: Integer);
var
  Offs, NextCode: array [0..MaxBits + 1] of Integer;
  I, Len, Left, Code, Rev, J, Step, Size: Integer;
  Entry: LongWord;
begin
  H.TableBits := TableBits;
  FillChar(H.Count, SizeOf(H.Count), 0);
  for I := 0 to N - 1 do
    Inc(H.Count[Lengths[I]]);
  H.Count[0] := 0;
  Left := 1;
  for Len := 1 to MaxBits do
  begin
    Left := Left shl 1 - H.Count[Len];
    if Left < 0 then
      Fail('oversubscribed Huffman code');
  end;

  Offs[1] := 0;
  for Len := 1 to MaxBits - 1 do
    Offs[Len + 1] := Offs[Len] + H.Count[Len];
  for I := 0 to N - 1 do
    if Lengths[I] <> 0 then
    begin
      H.Symbol[Offs[Lengths[I]]] := I;
      Inc(Offs[Lengths[I]]);
    end;

  Size := 1 shl TableBits;
  FillChar(H.Lookup, Size * SizeOf(LongWord), 0);
  Code := 0;
  for Len := 1 to MaxBits do
  begin
    Code := (Code + H.Count[Len - 1]) shl 1;
    NextCode[Len] := Code;
  end;
  for I := 0 to N - 1 do
  begin
    Len := Lengths[I];
    if (Len = 0) or (Len > TableBits) then
      Continue;
    Code := NextCode[Len];
    Inc(NextCode[Len]);
    { deflate sends codes from their top bit: reverse them for the lookup
      by the low bits of BitBuf }
    Rev := 0;
    for J := 1 to Len do
    begin
      Rev := (Rev shl 1) or (Code and 1);
      Code := Code shr 1;
    end;
    Entry := (LongWord(I) shl 4) or LongWord(Len);
    Step := 1 shl Len;
    J := Rev;
    while J < Size do
    begin
      H.Lookup[J] := Entry;
      Inc(J, Step);
    end;
  end;
end;

{ A code longer than the lookup table's bits, a bit at a time. }
function DecodeSlow(var S: TInflater; const H: THuffman): Integer;
var
  Code, First, Index, Count, Len: Integer;
begin
  Code := 0;
  First := 0;
  Index := 0;
  for Len := 1 to MaxBits do
  begin
    Code := Code or Integer(Bits(S, 1));
    Count := H.Count[Len];
    if Code - Count < First then
      Exit(H.Symbol[Index + (Code - First)]);
    Inc(Index, Count);
    Inc(First, Count);
    First := First shl 1;
    Code := Code shl 1;
  end;
  Fail('invalid Huffman code');
  Result := 0;
end;

function Decode(var S: TInflater; const H: THuffman): Integer; inline;
var
  Entry: LongWord;
  Len: Integer;
begin
  if S.BitCount < MaxBits then
    Refill(S);
  Entry := H.Lookup[LongWord(S.BitBuf) and ((LongWord(1) shl H.TableBits) - 1)];
  Len := Entry and 15;
  if Len = 0 then
    Exit(DecodeSlow(S, H));
  S.BitBuf := S.BitBuf shr Len;
  Dec(S.BitCount, Len);
  Result := Entry shr 4;
end;

procedure StoredBlock(var S: TInflater);
var
  Len, NLen: Integer;
  P: PByte;
begin
  { to the byte boundary, then back to the input bytes BitBuf holds }
  S.BitBuf := S.BitBuf shr (S.BitCount and 7);
  Dec(S.BitCount, S.BitCount and 7);
  if S.Overrun * 8 > S.BitCount then
    Fail('unexpected end of data');
  P := S.InPos - (S.BitCount div 8 - S.Overrun);
  S.BitBuf := 0;
  S.BitCount := 0;
  S.Overrun := 0;
  if S.SrcEnd - P < 4 then
    Fail('unexpected end of data');
  Len := P[0] or (P[1] shl 8);
  NLen := P[2] or (P[3] shl 8);
  Inc(P, 4);
  if Len <> (not NLen) and $FFFF then
    Fail('stored block length check failed');
  if S.SrcEnd - P < Len then
    Fail('unexpected end of data');
  if S.DestEnd - S.Out < Len then
    Fail('data longer than expected');
  Move(P^, S.Out^, Len);
  Inc(S.Out, Len);
  S.InPos := P + Len;
end;

procedure FixedCodes(var S: TInflater);
var
  Lengths: array [0..287] of Byte;
  I: Integer;
begin
  for I := 0 to 143 do
    Lengths[I] := 8;
  for I := 144 to 255 do
    Lengths[I] := 9;
  for I := 256 to 279 do
    Lengths[I] := 7;
  for I := 280 to 287 do
    Lengths[I] := 8;
  BuildHuffman(S.Lit, @Lengths[0], 288, LitTableBits);
  for I := 0 to 29 do
    Lengths[I] := 5;
  BuildHuffman(S.Dist, @Lengths[0], 30, DistTableBits);
end;

procedure DynamicCodes(var S: TInflater);
var
  Lengths: array [0..319] of Byte;
  NLen, NDist, NCode, I, Sym, Rep, Prev: Integer;
begin
  NLen := Bits(S, 5) + 257;
  NDist := Bits(S, 5) + 1;
  NCode := Bits(S, 4) + 4;
  if (NLen > 286) or (NDist > 30) then
    Fail('bad dynamic block counts');
  FillChar(Lengths, SizeOf(Lengths), 0);
  for I := 0 to NCode - 1 do
    Lengths[CodeLenOrder[I]] := Bits(S, 3);
  { the code length code: its table needs 7 bits }
  BuildHuffman(S.Lit, @Lengths[0], 19, 7);

  FillChar(Lengths, SizeOf(Lengths), 0);
  I := 0;
  while I < NLen + NDist do
  begin
    Sym := Decode(S, S.Lit);
    if Sym < 16 then
    begin
      Lengths[I] := Sym;
      Inc(I);
      Continue;
    end;
    Prev := 0;
    case Sym of
      16:
        begin
          if I = 0 then
            Fail('repeat with no previous length');
          Prev := Lengths[I - 1];
          Rep := 3 + Bits(S, 2);
        end;
      17: Rep := 3 + Bits(S, 3);
      else Rep := 11 + Bits(S, 7);
    end;
    if I + Rep > NLen + NDist then
      Fail('too many code lengths');
    FillChar(Lengths[I], Rep, Prev);
    Inc(I, Rep);
  end;
  if Lengths[256] = 0 then
    Fail('no end of block code');
  BuildHuffman(S.Lit, @Lengths[0], NLen, LitTableBits);
  BuildHuffman(S.Dist, @Lengths[NLen], NDist, DistTableBits);
end;

{ The literal / length and distance codes of a block, up to its end of
  block code. The bit buffer is in locals (FPC keeps a record's fields in
  memory), refilled once a symbol: 56 bits cover a length's code (15),
  its extra bits (5), the distance's code (15) and extra bits (13). }
procedure CodesBlock(var S: TInflater);
var
  BitBuf: QWord;
  BitCount, Overrun, Sym, Len, Dist, LitMask, DistMask: Integer;
  InPos, SrcEnd, SrcFast, Out, From, Dest, DestEnd: PByte;
  LitLookup, DistLookup: PLongWord;
  Entry: LongWord;
begin
  { no nested procedures or try blocks here: both keep the locals out of
    registers. A failure raises, and the state isn't used after it. }
  BitBuf := S.BitBuf;
  BitCount := S.BitCount;
  InPos := S.InPos;
  Overrun := S.Overrun;
  SrcEnd := S.SrcEnd;
  SrcFast := SrcEnd - 8;
  Out := S.Out;
  Dest := S.Dest;
  DestEnd := S.DestEnd;
  LitLookup := @S.Lit.Lookup[0];
  DistLookup := @S.Dist.Lookup[0];
  LitMask := (1 shl S.Lit.TableBits) - 1;
  DistMask := (1 shl S.Dist.TableBits) - 1;
  while True do
  begin
    if BitCount <= 56 then
    begin
      if InPos <= SrcFast then
      begin
        { the next 8 bytes at once, keeping the whole bytes that fit }
        BitBuf := BitBuf or (PQWord(InPos)^ shl BitCount);
        Inc(InPos, (63 - BitCount) shr 3);
        BitCount := BitCount or 56;
      end else
        while BitCount <= 56 do
        begin
          if InPos < SrcEnd then
          begin
            BitBuf := BitBuf or (QWord(InPos^) shl BitCount);
            Inc(InPos);
          end else
            Inc(Overrun);
          Inc(BitCount, 8);
        end;
    end;

    Entry := LitLookup[LongWord(BitBuf) and LitMask];
    Len := Entry and 15;
    if Len <> 0 then
    begin
      BitBuf := BitBuf shr Len;
      Dec(BitCount, Len);
      Sym := Entry shr 4;
    end else
    begin
      S.BitBuf := BitBuf;
      S.BitCount := BitCount;
      S.InPos := InPos;
      S.Overrun := Overrun;
      Sym := DecodeSlow(S, S.Lit);
      Refill(S);
      BitBuf := S.BitBuf;
      BitCount := S.BitCount;
      InPos := S.InPos;
      Overrun := S.Overrun;
    end;

    if Sym < 256 then
    begin
      if Out >= DestEnd then
        Fail('data longer than expected');
      Out^ := Sym;
      Inc(Out);
      Continue;
    end;
    if Sym = 256 then
      Break;
    Dec(Sym, 257);
    if Sym > 28 then
      Fail('bad length code');
    Len := LenExtra[Sym];
    Dist := LongWord(BitBuf) and ((LongWord(1) shl Len) - 1);
    BitBuf := BitBuf shr Len;
    Dec(BitCount, Len);
    Len := LenBase[Sym] + Dist;

    Entry := DistLookup[LongWord(BitBuf) and DistMask];
    Sym := Entry and 15;
    if Sym <> 0 then
    begin
      BitBuf := BitBuf shr Sym;
      Dec(BitCount, Sym);
      Sym := Entry shr 4;
    end else
    begin
      S.BitBuf := BitBuf;
      S.BitCount := BitCount;
      S.InPos := InPos;
      S.Overrun := Overrun;
      Sym := DecodeSlow(S, S.Dist);
      Refill(S);
      BitBuf := S.BitBuf;
      BitCount := S.BitCount;
      InPos := S.InPos;
      Overrun := S.Overrun;
    end;
    if Sym > 29 then
      Fail('bad distance code');
    Dist := DistExtra[Sym];
    Entry := LongWord(BitBuf) and ((LongWord(1) shl Dist) - 1);
    BitBuf := BitBuf shr Dist;
    Dec(BitCount, Dist);
    Dist := DistBase[Sym] + Integer(Entry);

    if Dist > Out - Dest then
      Fail('distance too far back');
    if Len > DestEnd - Out then
      Fail('data longer than expected');
    From := Out - Dist;
    if (Dist >= 8) and (DestEnd - Out >= Len + 8) then
    begin
      { 8 bytes at a time, maybe past Len (there is room): the copies
        don't overlap within 8 }
      repeat
        PQWord(Out)^ := PQWord(From)^;
        Inc(Out, 8);
        Inc(From, 8);
        Dec(Len, 8);
      until Len <= 0;
      Inc(Out, Len);
    end else
      while Len > 0 do
      begin
        Out^ := From^;
        Inc(Out);
        Inc(From);
        Dec(Len);
      end;
  end;
  S.BitBuf := BitBuf;
  S.BitCount := BitCount;
  S.InPos := InPos;
  S.Overrun := Overrun;
  S.Out := Out;
end;

procedure InflateRawData(const Src: PByte; const SrcSize: PtrInt;
  const Dest: PByte; const DestSize: PtrInt);
var
  S: TInflater;
  Last: Boolean;
begin
  S.Overrun := 0;
  S.BitBuf := 0;
  S.BitCount := 0;
  S.Src := Src;
  S.SrcEnd := Src + SrcSize;
  S.InPos := Src;
  S.Dest := Dest;
  S.Out := Dest;
  S.DestEnd := Dest + DestSize;
  repeat
    Last := Bits(S, 1) <> 0;
    case Bits(S, 2) of
      0: StoredBlock(S);
      1:
        begin
          FixedCodes(S);
          CodesBlock(S);
        end;
      2:
        begin
          DynamicCodes(S);
          CodesBlock(S);
        end;
      else Fail('bad block type');
    end;
    { the bytes fed past the end must not have been used }
    if S.Overrun * 8 > S.BitCount then
      Fail('unexpected end of data');
  until Last;
  if S.Out <> S.DestEnd then
    Fail(Format('data shorter than expected (%d of %d bytes)', [S.Out - S.Dest, DestSize]));
end;

end.
