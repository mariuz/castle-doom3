{
  Castle Doom 3: the player's physics (idPhysics_Player): a 32 wide box swept
  through the triangles around it, its walking, falling, jumping, step ups
  (pm_stepsize 16) and sliding along what it hits.
  Everything here is in Doom 3 coordinates (z up).
}
unit Doom3PlayerPhysics;

{$mode objfpc}{$H+}{$J-}

interface

uses
  Classes, CastleVectors, CastleBoxes;

const
  { pm_bboxwidth 32, pm_stepsize 16, pm_jumpheight 48, g_gravity 1066 }
  D3PlayerHalfWidth = 16;
  D3PlayerStepSize = 16;
  D3PlayerJumpHeight = 48;
  D3PlayerGravity = 1066;

type
  { A triangle the box is swept against. N points out of what it bounds. }
  TD3ClipTriangle = record
    A, B, C, N: TVector3;
    Mins, Maxs: TVector3;
    { blocks from behind too (an entity's surfaces) }
    TwoSided: Boolean;
    { of a monster's or character's box }
    Body: Boolean;
    { what it belongs to (only compared) }
    Item: Pointer;
  end;
  PD3ClipTriangle = ^TD3ClipTriangle;

  TD3BoxTrace = record
    { how far of the move the box gets (1: all of it) }
    Fraction: Single;
    EndPos, Normal: TVector3;
    Item: Pointer;
  end;

  { The triangles around the player, and sweeps of boxes through them
    (idClip::Translation). }
  TD3ClipSoup = class
  strict private
    FTriangles: array of TD3ClipTriangle;
    FCount: Integer;
  public
    { what is added now is a monster's or character's box }
    Bodies: Boolean;
    { Trace passes through those }
    SkipBodies: Boolean;
    procedure Clear;
    procedure Add(const T: TD3ClipTriangle);
    { A triangle; its normal from the winding (counter-clockwise seen from
      outside) unless given. Degenerate ones are left out. }
    procedure AddTriangle(const A, B, C: TVector3; const TwoSided: Boolean; const Item: Pointer);
    procedure AddTriangle(const A, B, C, N: TVector3; const TwoSided: Boolean; const Item: Pointer);
    { A box turned as its half axes say (their right-handed order). }
    procedure AddBox(const Center, HalfX, HalfY, HalfZ: TVector3; const Item: Pointer);
    property Count: Integer read FCount;
    { The box Mins..Maxs (around its origin) from Start along Delta. }
    function Trace(const Start, Delta, Mins, Maxs: TVector3): TD3BoxTrace;
    { The sum of the normals of what is within Depth under the box
      (idPhysics_Actor's ground contacts), normalized. }
    function GroundContacts(const Origin, Mins, Maxs: TVector3; const Depth: Single;
      out Normal: TVector3; out Item: Pointer): Boolean;
  end;

  { How a monster's step went (idPhysics_Monster's MM_OK, MM_SLIDING,
    MM_BLOCKED) }
  TD3StepResult = (srFree, srSliding, srBlocked);

  TD3GatherEvent = procedure (const Soup: TD3ClipSoup; const Region: TBox3D) of object;

  TD3PlayerCommand = record
    { -1..1 each }
    Forward, Right: Single;
    Jump: Boolean;
    { the view's yaw direction (horizontal, normalized) }
    ViewForward: TVector3;
    { units a second }
    Speed: Single;
  end;

  TD3PlayerPhysics = class
  strict private
    FSoup: TD3ClipSoup;
    FRegion: TBox3D;
    FRegionValid: Boolean;
    FH: Single;
    function Mins: TVector3;
    function Maxs: TVector3;
    function Trace(const Start, Delta: TVector3): TD3BoxTrace;
    procedure Friction;
    procedure Accelerate(const WishDir: TVector3; const WishSpeed, Accel: Single);
    procedure WalkMove;
    procedure AirMove;
    function CheckJump: Boolean;
  public
    Origin, Velocity: TVector3;
    { the box's height: 74, crouched 38 }
    Height: Single;
    { no jump (PMF_DUCKED and the like) }
    Ducked: Boolean;
    { no gravity (over a ladder's top) }
    NoGravity: Boolean;
    Command: TD3PlayerCommand;
    { PMF_TIME_KNOCKBACK: no friction and little control this much longer }
    KnockTime: Single;
    JumpHeld: Boolean;
    { results of CheckGround }
    GroundPlane, Walking: Boolean;
    GroundNormal: TVector3;
    GroundItem: Pointer;
    { of the tics since they were last cleared: the steps up (and down,
      negative), how often it jumped, the deepest fall that ended }
    StepUp, LandDrop: Single;
    { of the last StepTo }
    StepToHeight: Single;
    Jumps: Integer;
    { the highest point since it left the ground }
    PeakZ: Single;
    Airborne: Boolean;
    OnGather: TD3GatherEvent;
    constructor Create;
    destructor Destroy; override;
    { Things moved since the triangles were taken: take them again. }
    procedure Invalidate;
    procedure EnsureRegion(const Reach: Single);
    { Put somewhere: no velocity, no fall. }
    procedure Reset(const AOrigin: TVector3);
    { The box is in a floor (a lift rose into it, put there): up onto it. }
    procedure RiseOutOfFloor;
    procedure CheckGround;
    { One of Doom 3's physics frames (idPhysics_Player::MovePlayer). }
    procedure Tic(const H: Single);
    { idPhysics_Player::SlideMove; True when nothing was in the way }
    function SlideMove(const H: Single; const Gravity, DoStepUp, DoStepDown: Boolean): Boolean;
    { A walker's step of its own (the route walk): slides and steps like the
      player's walk, changing nothing but StepToHeight (the steps up and
      down). The new origin. }
    function StepTo(const AOrigin, Delta: TVector3): TVector3;
    { Room for a box this high with its bottom at Feet? }
    function RoomFor(const Feet: TVector3; const FromHeight, ToHeight: Single): Boolean;
    property Soup: TD3ClipSoup read FSoup;
  end;

{ A box moved by Delta, sliding along what it meets (idPhysics_Monster's
  SlideMove); Pos is where it starts and ends. }
function D3SlideBox(const Soup: TD3ClipSoup; var Pos: TVector3; const Delta, Mins, Maxs: TVector3): TD3StepResult;
{ A walking monster's step (idPhysics_Monster's StepMove): along the floor,
  up and down steps of at most MaxStep. OnFloor: a floor within MaxStep
  under where it ends. }
function D3StepBox(const Soup: TD3ClipSoup; var Pos: TVector3; const Delta, Mins, Maxs: TVector3;
  const MaxStep: Single; out OnFloor: Boolean): TD3StepResult;

implementation

uses
  Math;

const
  { CM_CLIP_EPSILON: boxes stop this far before what they hit }
  ClipEpsilon = 0.25;
  { CONTACT_EPSILON (and the sweeps' rounding) }
  ContactDepth = 0.25 + 0.05;
  MinWalkNormal = 0.7;
  OverClip = 1.001;

function ProjectOntoPlane(const V, Normal: TVector3; const OverBounce: Single = OverClip): TVector3;
var
  Backoff: Single;
begin
  Backoff := TVector3.DotProduct(V, Normal);
  if Backoff < 0 then
    Backoff := Backoff * OverBounce
  else
    Backoff := Backoff / OverBounce;
  Result := V - Normal * Backoff;
end;

function D3SlideBox(const Soup: TD3ClipSoup; var Pos: TVector3; const Delta, Mins, Maxs: TVector3): TD3StepResult;
var
  Move: TVector3;
  T: TD3BoxTrace;
  I: Integer;
begin
  Move := Delta;
  for I := 0 to 2 do
  begin
    T := Soup.Trace(Pos, Move, Mins, Maxs);
    Pos := T.EndPos;
    if T.Fraction >= 1 then
    begin
      if I = 0 then
        Exit(srFree);
      Exit(srSliding);
    end;
    { exactly along it: pushed off one plane, a monster placed between two
      it is a little in (recycling2's mancubus_2, between clip pillars) went
      into the other and never left }
    Move := Move * (1 - T.Fraction);
    Move := Move - T.Normal * TVector3.DotProduct(Move, T.Normal);
    { straight into it: nothing left }
    if Move.Length < Delta.Length * 0.005 then
      Break;
  end;
  Result := srBlocked;
end;

function D3StepBox(const Soup: TD3ClipSoup; var Pos: TVector3; const Delta, Mins, Maxs: TVector3;
  const MaxStep: Single; out OnFloor: Boolean): TD3StepResult;
const
  { steeper is no floor to step onto }
  MinFloorCosine = 0.7;

  { down onto the floor, or not at all }
  procedure Settle(var P: TVector3);
  var
    T: TD3BoxTrace;
  begin
    T := Soup.Trace(P, Vector3(0, 0, -MaxStep), Mins, Maxs);
    OnFloor := T.Fraction < 1;
    if OnFloor then
      P := T.EndPos;
  end;

var
  Level, Stepped: TVector3;
  StepResult: TD3StepResult;
  T: TD3BoxTrace;
begin
  Level := Pos;
  Result := D3SlideBox(Soup, Level, Delta, Mins, Maxs);
  if Result <> srFree then
  begin
    { up, along, down again: when that gets it further onto a floor }
    Stepped := Soup.Trace(Pos, Vector3(0, 0, MaxStep), Mins, Maxs).EndPos;
    StepResult := D3SlideBox(Soup, Stepped, Delta, Mins, Maxs);
    T := Soup.Trace(Stepped, Vector3(0, 0, -MaxStep), Mins, Maxs);
    if (StepResult <> srBlocked) and (T.Fraction < 1) and (T.Normal.Z >= MinFloorCosine) and
       (Sqr(T.EndPos.X - Pos.X) + Sqr(T.EndPos.Y - Pos.Y) >
        Sqr(Level.X - Pos.X) + Sqr(Level.Y - Pos.Y) + 1e-4) then
    begin
      Pos := T.EndPos;
      OnFloor := True;
      Exit(StepResult);
    end;
  end;
  Settle(Level);
  Pos := Level;
end;

{ When the box (half size Half around Center) moving by Delta meets the
  triangle: the separating axes' entry times, the last one is the hit and
  its axis the normal. T in parts of Delta, not limited to 1. Face: it is
  the triangle's plane that was met, not an edge of it. }
function SweepTriangle(const Center, Half, Delta: TVector3; const Tri: TD3ClipTriangle;
  out T: Single; out Normal: TVector3; out Face: Boolean): Boolean;
var
  P0, P1, P2, N, E: TVector3;
  Enter, Leave: Single;

  function Axis(const L: TVector3): Boolean;
  var
    D0, D1, D2, Lo, Hi, R, V, T0, T1, Len2: Single;
  begin
    Len2 := L.LengthSqr;
    if Len2 < 1e-6 then
      Exit(True);
    D0 := TVector3.DotProduct(P0, L);
    D1 := TVector3.DotProduct(P1, L);
    D2 := TVector3.DotProduct(P2, L);
    Lo := Min(D0, Min(D1, D2));
    Hi := Max(D0, Max(D1, D2));
    R := Half.X * Abs(L.X) + Half.Y * Abs(L.Y) + Half.Z * Abs(L.Z);
    V := TVector3.DotProduct(Delta, L);
    if Abs(V) < 1e-7 * Sqrt(Len2) then
      Exit((R >= Lo) and (-R <= Hi));
    if V > 0 then
    begin
      T0 := (Lo - R) / V;
      T1 := (Hi + R) / V;
    end else
    begin
      T0 := (Hi + R) / V;
      T1 := (Lo - R) / V;
    end;
    { the triangle's plane is asked first: an edge must be later to count }
    if T0 > Enter + 1e-5 then
    begin
      Enter := T0;
      Normal := L * (-Sign(V) / Sqrt(Len2));
      Face := False;
    end;
    Leave := Min(Leave, T1);
    Result := (Enter <= Leave) and (Leave >= 0);
  end;

  function EdgeAxes(const Edge: TVector3): Boolean;
  begin
    { Edge x the box's axes }
    Result := Axis(Vector3(0, Edge.Z, -Edge.Y)) and
      Axis(Vector3(-Edge.Z, 0, Edge.X)) and
      Axis(Vector3(Edge.Y, -Edge.X, 0));
  end;

var
  Into: Single;
begin
  Result := False;
  T := 0;
  Normal := Tri.N;
  Face := True;
  Into := TVector3.DotProduct(Delta, Tri.N);
  { out of it or along it }
  if (Into = 0) or ((Into > 0) and not Tri.TwoSided) then
    Exit;
  P0 := Tri.A - Center;
  P1 := Tri.B - Center;
  P2 := Tri.C - Center;
  N := Tri.N;
  Enter := -MaxSingle;
  Leave := MaxSingle;
  if not Axis(N) then
    Exit;
  Face := True;
  if not (Axis(Vector3(1, 0, 0)) and Axis(Vector3(0, 1, 0)) and Axis(Vector3(0, 0, 1))) then
    Exit;
  E := Tri.B - Tri.A;
  if not EdgeAxes(E) then
    Exit;
  E := Tri.C - Tri.B;
  if not EdgeAxes(E) then
    Exit;
  E := Tri.A - Tri.C;
  if not EdgeAxes(E) then
    Exit;
  if Enter < 0 then
  begin
    { in it already: no further in, but on out when most of the box is
      behind it }
    if (Into > -1e-4 * Delta.Length) or (TVector3.DotProduct(P0, Tri.N) > 0) then
      Exit;
    Normal := Tri.N;
    Face := True;
    T := 0;
    Exit(True);
  end;
  T := Enter;
  Result := True;
end;

{ TD3ClipSoup ---------------------------------------------------------------- }

procedure TD3ClipSoup.Clear;
begin
  FCount := 0;
end;

procedure TD3ClipSoup.Add(const T: TD3ClipTriangle);
begin
  if FCount = Length(FTriangles) then
    SetLength(FTriangles, Max(256, FCount * 2));
  FTriangles[FCount] := T;
  Inc(FCount);
end;

procedure TD3ClipSoup.AddTriangle(const A, B, C: TVector3; const TwoSided: Boolean; const Item: Pointer);
var
  N: TVector3;
begin
  N := TVector3.CrossProduct(B - A, C - A);
  if N.Length < 1e-4 then
    Exit;
  AddTriangle(A, B, C, N.Normalize, TwoSided, Item);
end;

procedure TD3ClipSoup.AddTriangle(const A, B, C, N: TVector3; const TwoSided: Boolean; const Item: Pointer);
var
  T: TD3ClipTriangle;
  I: Integer;
begin
  T.A := A;
  T.B := B;
  T.C := C;
  T.N := N;
  for I := 0 to 2 do
  begin
    T.Mins.Data[I] := Min(A.Data[I], Min(B.Data[I], C.Data[I]));
    T.Maxs.Data[I] := Max(A.Data[I], Max(B.Data[I], C.Data[I]));
  end;
  T.TwoSided := TwoSided;
  T.Body := Bodies;
  T.Item := Item;
  Add(T);
end;

procedure TD3ClipSoup.AddBox(const Center, HalfX, HalfY, HalfZ: TVector3; const Item: Pointer);

  procedure Face(const Out_, U, V: TVector3);
  var
    P: array [0..3] of TVector3;
  begin
    P[0] := Center + Out_ - U - V;
    P[1] := Center + Out_ + U - V;
    P[2] := Center + Out_ + U + V;
    P[3] := Center + Out_ - U + V;
    AddTriangle(P[0], P[1], P[2], False, Item);
    AddTriangle(P[0], P[2], P[3], False, Item);
  end;

begin
  Face(HalfX, HalfY, HalfZ);
  Face(-HalfX, HalfZ, HalfY);
  Face(HalfY, HalfZ, HalfX);
  Face(-HalfY, HalfX, HalfZ);
  Face(HalfZ, HalfX, HalfY);
  Face(-HalfZ, HalfY, HalfX);
end;

function TD3ClipSoup.Trace(const Start, Delta, Mins, Maxs: TVector3): TD3BoxTrace;
var
  BestDown, FaceT: Single;
  I, K: Integer;
  Tri: PD3ClipTriangle;
  Lo, Hi, Center, Half, N: TVector3;
  T, F, Down, EdgeT, EdgeDown: Single;
  Apart, Face: Boolean;
  EdgeN: TVector3;
  EdgeItem: Pointer;

  procedure Take(const AF: Single; const AN: TVector3; const AItem: Pointer; const ADown: Single);
  begin
    if (AF < Result.Fraction) or ((AF = Result.Fraction) and (AF < 1) and (ADown > BestDown)) then
    begin
      Result.Fraction := AF;
      Result.Normal := AN;
      Result.Item := AItem;
      BestDown := ADown;
    end;
  end;

begin
  Result.Fraction := 1;
  Result.Normal := TVector3.Zero;
  Result.Item := nil;
  Result.EndPos := Start + Delta;
  if Delta.IsPerfectlyZero then
    Exit;
  for K := 0 to 2 do
  begin
    Lo.Data[K] := Start.Data[K] + Mins.Data[K] + Min(0, Delta.Data[K]) - 1;
    Hi.Data[K] := Start.Data[K] + Maxs.Data[K] + Max(0, Delta.Data[K]) + 1;
  end;
  Center := Start + (Mins + Maxs) * 0.5;
  Half := (Maxs - Mins) * 0.5;
  BestDown := 0;
  FaceT := MaxSingle;
  EdgeT := MaxSingle;
  EdgeDown := 0;
  EdgeItem := nil;
  EdgeN := TVector3.Zero;
  for I := 0 to FCount - 1 do
  begin
    Tri := @FTriangles[I];
    Apart := (Tri^.Mins.X > Hi.X) or (Tri^.Maxs.X < Lo.X) or
      (Tri^.Mins.Y > Hi.Y) or (Tri^.Maxs.Y < Lo.Y) or
      (Tri^.Mins.Z > Hi.Z) or (Tri^.Maxs.Z < Lo.Z);
    if Apart or (SkipBodies and Tri^.Body) or not SweepTriangle(Center, Half, Delta, Tri^, T, N, Face) then
      Continue;
    Down := -TVector3.DotProduct(Delta, N);
    if Down <= 0 then
      Continue;
    if Face then
    begin
      FaceT := Min(FaceT, T);
      F := Max(0, T - ClipEpsilon / Down);
      Take(F, N, Tri^.Item, Down);
    end else
    if (T < EdgeT) or ((T = EdgeT) and (Down > EdgeDown)) then
    begin
      EdgeT := T;
      EdgeDown := Down;
      EdgeN := N;
      EdgeItem := Tri^.Item;
    end;
  end;
  { an edge counts when it is met before any surface: the edge between two
    triangles of a floor is met after the floor, but stopping ClipEpsilon
    before it would come first }
  if EdgeT < FaceT then
    Take(Max(0, EdgeT - ClipEpsilon / EdgeDown), EdgeN, EdgeItem, EdgeDown);
  if Result.Fraction < 1 then
    Result.EndPos := Start + Delta * Result.Fraction;
end;

function TD3ClipSoup.GroundContacts(const Origin, Mins, Maxs: TVector3; const Depth: Single;
  out Normal: TVector3; out Item: Pointer): Boolean;
var
  I: Integer;
  Tri: PD3ClipTriangle;
  Lo, Hi, Center, Half, N, Delta: TVector3;
  T, Best: Single;
  Face: Boolean;
begin
  Result := False;
  Normal := TVector3.Zero;
  Item := nil;
  Delta := Vector3(0, 0, -Depth);
  Lo := Origin + Mins + Delta;
  Hi := Origin + Maxs;
  Center := Origin + (Mins + Maxs) * 0.5;
  Half := (Maxs - Mins) * 0.5;
  Best := MaxSingle;
  for I := 0 to FCount - 1 do
  begin
    Tri := @FTriangles[I];
    if (Tri^.Mins.X > Hi.X) or (Tri^.Maxs.X < Lo.X) or
       (Tri^.Mins.Y > Hi.Y) or (Tri^.Maxs.Y < Lo.Y) or
       (Tri^.Mins.Z > Hi.Z) or (Tri^.Maxs.Z < Lo.Z) then
      Continue;
    if not SweepTriangle(Center, Half, Delta, Tri^, T, N, Face) or (T > 1) then
      Continue;
    Normal := Normal + N;
    Result := True;
    if T < Best then
    begin
      Best := T;
      Item := Tri^.Item;
    end;
  end;
  if Result then
    Normal := Normal.Normalize;
end;

{ TD3PlayerPhysics ----------------------------------------------------------- }

constructor TD3PlayerPhysics.Create;
begin
  inherited Create;
  FSoup := TD3ClipSoup.Create;
  Height := 74;
  GroundNormal := Vector3(0, 0, 1);
  Command.ViewForward := Vector3(1, 0, 0);
end;

destructor TD3PlayerPhysics.Destroy;
begin
  FSoup.Free;
  inherited Destroy;
end;

function TD3PlayerPhysics.Mins: TVector3;
begin
  Result := Vector3(-D3PlayerHalfWidth, -D3PlayerHalfWidth, 0);
end;

function TD3PlayerPhysics.Maxs: TVector3;
begin
  Result := Vector3(D3PlayerHalfWidth, D3PlayerHalfWidth, Height);
end;

function TD3PlayerPhysics.Trace(const Start, Delta: TVector3): TD3BoxTrace;
begin
  Result := FSoup.Trace(Start, Delta, Mins, Maxs);
end;

procedure TD3PlayerPhysics.Invalidate;
begin
  FRegionValid := False;
end;

procedure TD3PlayerPhysics.EnsureRegion(const Reach: Single);
var
  Need: TBox3D;
begin
  if not Assigned(OnGather) then
    Exit;
  Need := Box3D(Origin + Mins, Origin + Vector3(D3PlayerHalfWidth, D3PlayerHalfWidth, 74)).Grow(Reach);
  if FRegionValid and FRegion.Contains(Need.Min) and FRegion.Contains(Need.Max) then
    Exit;
  FRegion := Need.Grow(64);
  FRegionValid := True;
  FSoup.Clear;
  OnGather(FSoup, FRegion);
end;

procedure TD3PlayerPhysics.Reset(const AOrigin: TVector3);
begin
  Origin := AOrigin;
  Velocity := TVector3.Zero;
  KnockTime := 0;
  Airborne := False;
  PeakZ := AOrigin.Z;
  GroundPlane := False;
  Walking := False;
  FRegionValid := False;
end;

procedure TD3PlayerPhysics.RiseOutOfFloor;
var
  T: TD3BoxTrace;
begin
  EnsureRegion(40);
  { not onto the back of a low monster that ran into it }
  FSoup.SkipBodies := True;
  T := Trace(Origin + Vector3(0, 0, D3PlayerStepSize + 2), Vector3(0, 0, -(D3PlayerStepSize + 2)));
  FSoup.SkipBodies := False;
  if (T.Fraction > 0) and (T.Fraction < 1) and (T.Normal.Z >= MinWalkNormal) and
     (T.EndPos.Z > Origin.Z + 0.001) then
    Origin.Z := T.EndPos.Z;
end;

procedure TD3PlayerPhysics.CheckGround;
var
  N: TVector3;
  Drop: Single;
begin
  Walking := False;
  GroundPlane := FSoup.GroundContacts(Origin, Mins, Maxs, ContactDepth, N, GroundItem);
  if GroundPlane then
  begin
    { thrown off the ground }
    if (Velocity.Z > 0) and (TVector3.DotProduct(Velocity, N) > 10) then
    begin
      GroundPlane := False;
      GroundItem := nil;
    end else
    begin
      GroundNormal := N;
      if N.Z < MinWalkNormal then
      begin
        { no dying of sliding down a steep slope }
        if Velocity.Z < -150 then
          Velocity.Z := -150;
      end else
        Walking := True;
    end;
  end;
  if GroundPlane then
  begin
    if Airborne then
    begin
      Drop := PeakZ - Origin.Z;
      if Drop > LandDrop then
        LandDrop := Drop;
    end;
    Airborne := False;
    PeakZ := Origin.Z;
  end else
  begin
    GroundNormal := Vector3(0, 0, 1);
    if not Airborne then
      PeakZ := Origin.Z;
    Airborne := True;
    PeakZ := Max(PeakZ, Origin.Z);
  end;
end;

procedure TD3PlayerPhysics.Friction;
var
  V: TVector3;
  Speed, NewSpeed: Single;
begin
  V := Velocity;
  if Walking then
    V.Z := 0;
  Speed := V.Length;
  if Speed < 1 then
  begin
    if Abs(Velocity.Z) < 1e-5 then
      Velocity := TVector3.Zero
    else
      Velocity := Vector3(0, 0, Velocity.Z);
    Exit;
  end;
  { pm_airfriction 0 }
  if not Walking or (KnockTime > 0) then
    Exit;
  { pm_friction 6, pm_stopspeed 100 }
  NewSpeed := Max(0, Speed - Max(Speed, 100) * 6 * FH);
  Velocity := Velocity * (NewSpeed / Speed);
end;

procedure TD3PlayerPhysics.Accelerate(const WishDir: TVector3; const WishSpeed, Accel: Single);
var
  Add: Single;
begin
  Add := WishSpeed - TVector3.DotProduct(Velocity, WishDir);
  if Add <= 0 then
    Exit;
  Velocity := Velocity + WishDir * Min(Accel * FH * WishSpeed, Add);
end;

function TD3PlayerPhysics.CheckJump: Boolean;
begin
  Result := Command.Jump and not JumpHeld and not Ducked;
  if not Result then
    Exit;
  GroundPlane := False;
  Walking := False;
  JumpHeld := True;
  Inc(Jumps);
  Velocity.Z := Velocity.Z + Sqrt(2 * D3PlayerJumpHeight * D3PlayerGravity);
end;

procedure TD3PlayerPhysics.AirMove;
var
  Fwd, Right, Wish: TVector3;
  Speed: Single;
begin
  Friction;
  Fwd := Command.ViewForward;
  Right := Vector3(Fwd.Y, -Fwd.X, 0);
  Wish := Fwd * Command.Forward + Right * Command.Right;
  if not Wish.IsZero then
  begin
    Speed := Command.Speed * Min(1, Max(Abs(Command.Forward), Abs(Command.Right)));
    Accelerate(Wish.Normalize, Speed, 1);
  end;
  if GroundPlane then
    Velocity := ProjectOntoPlane(Velocity, GroundNormal);
  SlideMove(FH, not NoGravity, NoGravity, False);
end;

procedure TD3PlayerPhysics.WalkMove;
var
  Fwd, Right, Wish, Old: TVector3;
  Speed, Accel, OldVel, NewVel: Single;
begin
  if CheckJump then
  begin
    AirMove;
    Exit;
  end;
  Friction;
  Fwd := Command.ViewForward;
  Right := Vector3(Fwd.Y, -Fwd.X, 0);
  Fwd := ProjectOntoPlane(Fwd, GroundNormal).Normalize;
  Right := ProjectOntoPlane(Right, GroundNormal).Normalize;
  Wish := Fwd * Command.Forward + Right * Command.Right;
  if not Wish.IsZero then
  begin
    Speed := Command.Speed * Min(1, Max(Abs(Command.Forward), Abs(Command.Right)));
    if KnockTime > 0 then
      Accel := 1
    else
      Accel := 10;
    Accelerate(Wish.Normalize, Speed, Accel);
  end;
  if KnockTime > 0 then
    Velocity.Z := Velocity.Z - D3PlayerGravity * FH;
  Old := Velocity;
  Velocity := ProjectOntoPlane(Velocity, GroundNormal);
  { not slower up or down a slope }
  if TVector3.DotProduct(Old, Velocity) > 0 then
  begin
    NewVel := Velocity.LengthSqr;
    OldVel := Old.LengthSqr;
    if (NewVel > 1) and (OldVel > 1) then
      Velocity := Velocity * Sqrt(OldVel / NewVel);
  end;
  if (Velocity.X = 0) and (Velocity.Y = 0) then
    Exit;
  SlideMove(FH, False, True, True);
end;

procedure TD3PlayerPhysics.Tic(const H: Single);
begin
  FH := H;
  if not Command.Jump then
    JumpHeld := False;
  EnsureRegion(Velocity.Length * H + D3PlayerStepSize * 2 + 8);
  CheckGround;
  if KnockTime > 0 then
    KnockTime := KnockTime - H;
  if Walking and not NoGravity then
    WalkMove
  else
    AirMove;
  CheckGround;
end;

function TD3PlayerPhysics.SlideMove(const H: Single; const Gravity, DoStepUp, DoStepDown: Boolean): Boolean;
const
  MaxClipPlanes = 5;
var
  Planes: array [0..MaxClipPlanes - 1] of TVector3;
  NumPlanes, Bump, I, J, K: Integer;
  TimeLeft: Single;
  EndVel, ClipVel, EndClipVel, Dir: TVector3;
  T, StepT, DownT: TD3BoxTrace;
  NearGround, Found, Stopped: Boolean;
begin
  Result := True;
  if Gravity then
  begin
    EndVel := Velocity - Vector3(0, 0, D3PlayerGravity * H);
    Velocity := (Velocity + EndVel) * 0.5;
    if GroundPlane then
      Velocity := ProjectOntoPlane(Velocity, GroundNormal);
  end else
    EndVel := Velocity;
  TimeLeft := H;
  NumPlanes := 0;
  { never turn against the ground plane, nor the velocity }
  if GroundPlane then
  begin
    Planes[0] := GroundNormal;
    NumPlanes := 1;
  end;
  if Velocity.IsZero then
    Planes[NumPlanes] := TVector3.Zero
  else
    Planes[NumPlanes] := Velocity.Normalize;
  Inc(NumPlanes);

  for Bump := 0 to 3 do
  begin
    T := Trace(Origin, Velocity * TimeLeft);
    TimeLeft := TimeLeft * (1 - T.Fraction);
    Origin := T.EndPos;
    if T.Fraction >= 1 then
      Break;
    Result := False;
    if DoStepUp then
    begin
      NearGround := GroundPlane or NoGravity;
      if not NearGround then
      begin
        DownT := Trace(Origin, Vector3(0, 0, -D3PlayerStepSize));
        NearGround := (DownT.Fraction < 1) and (DownT.Normal.Z > MinWalkNormal);
      end;
      if NearGround then
      begin
        DownT := Trace(Origin, Vector3(0, 0, D3PlayerStepSize));
        StepT := Trace(DownT.EndPos, Velocity * TimeLeft);
        DownT := Trace(StepT.EndPos, Vector3(0, 0, -D3PlayerStepSize));
        if (DownT.Fraction >= 1) or (DownT.Normal.Z > MinWalkNormal) then
        begin
          if (StepT.Fraction >= 1) or (StepT.Fraction > T.Fraction) then
          begin
            StepUp := StepUp + DownT.EndPos.Z - Origin.Z;
            Origin := DownT.EndPos;
            TimeLeft := TimeLeft * (1 - StepT.Fraction);
            if StepT.Fraction >= 1 then
              Break;
            T := StepT;
          end;
        end;
      end;
    end;
    if NumPlanes >= MaxClipPlanes then
    begin
      Velocity := TVector3.Zero;
      Exit;
    end;
    { the same plane again: out along it a little }
    Found := False;
    for I := 0 to NumPlanes - 1 do
      if TVector3.DotProduct(T.Normal, Planes[I]) > 0.999 then
      begin
        Velocity := Velocity + T.Normal;
        Found := True;
        Break;
      end;
    if Found then
      Continue;
    Planes[NumPlanes] := T.Normal;
    Inc(NumPlanes);
    { the velocity along all of the planes }
    for I := 0 to NumPlanes - 1 do
    begin
      if TVector3.DotProduct(Velocity, Planes[I]) >= 0.1 then
        Continue;
      ClipVel := ProjectOntoPlane(Velocity, Planes[I]);
      EndClipVel := ProjectOntoPlane(EndVel, Planes[I]);
      for J := 0 to NumPlanes - 1 do
      begin
        if (J = I) or (TVector3.DotProduct(ClipVel, Planes[J]) >= 0.1) then
          Continue;
        ClipVel := ProjectOntoPlane(ClipVel, Planes[J]);
        EndClipVel := ProjectOntoPlane(EndClipVel, Planes[J]);
        if TVector3.DotProduct(ClipVel, Planes[I]) >= 0 then
          Continue;
        { along the crease of the two }
        Dir := TVector3.CrossProduct(Planes[I], Planes[J]);
        if Dir.IsZero then
          Dir := TVector3.Zero
        else
          Dir := Dir.Normalize;
        ClipVel := Dir * TVector3.DotProduct(Dir, Velocity);
        EndClipVel := Dir * TVector3.DotProduct(Dir, EndVel);
        Stopped := False;
        for K := 0 to NumPlanes - 1 do
          if (K <> I) and (K <> J) and (TVector3.DotProduct(ClipVel, Planes[K]) < 0.1) then
            Stopped := True;
        if Stopped then
        begin
          Velocity := TVector3.Zero;
          Exit;
        end;
      end;
      Velocity := ClipVel;
      EndVel := EndClipVel;
      Break;
    end;
  end;

  if DoStepDown and GroundPlane then
  begin
    DownT := Trace(Origin, Vector3(0, 0, -D3PlayerStepSize));
    if (DownT.Fraction > 1e-4) and (DownT.Fraction < 1) then
    begin
      StepUp := StepUp + DownT.EndPos.Z - Origin.Z;
      Origin := DownT.EndPos;
    end;
  end;
  if Gravity then
    Velocity := EndVel;
  { to a stop when the horizontal velocity turned round }
  if Velocity.X * EndVel.X + Velocity.Y * EndVel.Y < 0 then
    Velocity := Vector3(0, 0, Velocity.Z);
end;

function TD3PlayerPhysics.StepTo(const AOrigin, Delta: TVector3): TVector3;
const
  { a running player's tic: steps are climbed one at a time }
  MaxPiece = 4;
var
  WasOrigin, WasVelocity, WasNormal: TVector3;
  WasStep, WasDrop, WasPeak: Single;
  WasPlane, WasWalking, WasAirborne: Boolean;
  WasItem: Pointer;
  Pieces, I: Integer;
begin
  WasOrigin := Origin;
  WasVelocity := Velocity;
  WasNormal := GroundNormal;
  WasStep := StepUp;
  WasDrop := LandDrop;
  WasPeak := PeakZ;
  WasPlane := GroundPlane;
  WasWalking := Walking;
  WasAirborne := Airborne;
  WasItem := GroundItem;
  Origin := AOrigin;
  StepUp := 0;
  EnsureRegion(Delta.Length + D3PlayerStepSize * 2 + 8);
  Pieces := Max(1, Ceil(Delta.Length / MaxPiece));
  for I := 1 to Pieces do
  begin
    Velocity := TVector3.Zero;
    CheckGround;
    { as a tic's velocity: the clipping's thresholds are speeds }
    Velocity := Delta * (60 / Pieces);
    SlideMove(1 / 60, False, True, True);
  end;
  Result := Origin;
  StepToHeight := StepUp;
  Origin := WasOrigin;
  Velocity := WasVelocity;
  GroundNormal := WasNormal;
  StepUp := WasStep;
  LandDrop := WasDrop;
  PeakZ := WasPeak;
  GroundPlane := WasPlane;
  Walking := WasWalking;
  Airborne := WasAirborne;
  GroundItem := WasItem;
end;

function TD3PlayerPhysics.RoomFor(const Feet: TVector3; const FromHeight, ToHeight: Single): Boolean;
var
  WasOrigin: TVector3;
begin
  WasOrigin := Origin;
  Origin := Feet;
  EnsureRegion(40);
  Origin := WasOrigin;
  Result := FSoup.Trace(Feet, Vector3(0, 0, ToHeight - FromHeight),
    Vector3(-D3PlayerHalfWidth, -D3PlayerHalfWidth, 0),
    Vector3(D3PlayerHalfWidth, D3PlayerHalfWidth, FromHeight)).Fraction >= 1;
end;

end.
