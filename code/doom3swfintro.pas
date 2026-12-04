{
  Copyright 2026 Castle Doom 3 developers.

  This program is free software; you can redistribute it and/or modify it
  under the terms of the GNU General Public License as published by the Free
  Software Foundation; either version 2 of the License, or (at your option)
  any later version.

  Doom 3 BFG's new game intros: the Flash movies generated/swf/doomintro,
  roeintro and leintro.bswf, played before a new game's first map like
  idMenuHandler_Shell's ShowDoomIntro, ShowROEIntro and ShowLEIntro in the
  Doom 3 BFG source (neo/d3xp/menus/MenuHandler_Shell.cpp). The movie's
  "info<n>" sprites hold the lines of text; once the movie (or the line
  before) puts one on its "active" frame, its text types itself (the
  teletype sound for each character) and then:

  - Doom 3: scrolls up 1.5 movie pixels a frame, the next line starting
    when it is far enough up, fading out near the top; the last one gone,
    the game starts. The video gui/intro/introloop plays behind them and
    the movie's playVo() starts the voice (gui/doomintro).
  - Resurrection of Evil: lines in pairs (a date, then what happened); a
    pair typed, both fade out over 3 s and the next pair types. The video
    gui/intro/marsflyby plays behind them.
  - The Lost Mission: one text of three lines, faded out over 3 s.

  Doom 3 BFG can't skip them; here Skip (Escape in the menu) does.
}
unit Doom3SwfIntro;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleImages,
  Doom3Swf;

type
  TD3SwfIntro = class
  strict private
    type
      TLine = class
        Index, LineCount: Integer;
        Sprite: TSwfSpriteInstance;
        Text: TSwfTextInstance;
        Started: Boolean;
        FadeStart: Double;
      end;
    var
      FMovie: TD3Swf;
      FGameType: Integer;
      FLines: specialize TObjectList<TLine>;
      FDone, FSkipped: Boolean;
      FImg: TSwfSpriteInstance;
      FVideoFile: String;
      FVideoLoop: Boolean;
      FVideoTime: Double;
      FVoStarted: Boolean;
    procedure Ignore(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure PlayVo(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure EnterFrame(const Sprite: TSwfSpriteInstance);
    procedure Activate(const Index: Integer);
    procedure Finish;
    procedure UpdateVideo;
    function GetOnSound: TSwfSoundEvent;
    procedure SetOnSound(const Value: TSwfSoundEvent);
  public
    constructor Create;
    destructor Destroy; override;
    { the movie of a new game type (0 Doom 3, 1 Resurrection of Evil, 2 the
      Lost Mission) with its texts; False when the data hasn't it }
    function Load(const AGameType: Integer): Boolean;
    procedure Update(const Seconds: Single);
    { ends it now (the game starts) }
    procedure Skip;
    property Movie: TD3Swf read FMovie;
    property GameType: Integer read FGameType;
    { the last text is gone: start the game }
    property Done: Boolean read FDone;
    property Skipped: Boolean read FSkipped;
    { the sound shaders it plays: the voice, the teletype's characters }
    property OnSound: TSwfSoundEvent read GetOnSound write SetOnSound;
    { the log line of where it is }
    function Describe: String;
  end;

{ generated/swf/<movie>.bswf of a new game type }
function SwfIntroMovie(const GameType: Integer): String;

implementation

uses
  Math, CastleLog, CastleUtils,
  Doom3Decls, Doom3Roq;

const
  TypeSound = 'gui/teletype/print_text';
  VoiceSound = 'gui/doomintro';
  { MenuHandler_Shell's line height and limits (movie pixels) }
  ScrollLine = 36;
  ScrollGone = 350;
  ScrollNext = 665;
  ScrollFade = 450;
  ScrollStep = 1.5;
  FadeSeconds = 3;

function SwfIntroMovie(const GameType: Integer): String;
begin
  case GameType of
    1: Result := 'generated/swf/roeintro.bswf';
    2: Result := 'generated/swf/leintro.bswf';
    else Result := 'generated/swf/doomintro.bswf';
  end;
end;

{ "#str_a #str_b": the strings joined by Sep }
function Lang(const Ids: array of String; const Sep: String = ' '): String;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(Ids) do
  begin
    if I > 0 then
      Result := Result + Sep;
    Result := Result + D3LangString(Ids[I]);
  end;
end;

constructor TD3SwfIntro.Create;
begin
  inherited Create;
  FMovie := TD3Swf.Create;
  FLines := specialize TObjectList<TLine>.Create(True);
end;

destructor TD3SwfIntro.Destroy;
begin
  FreeAndNil(FMovie);
  FreeAndNil(FLines);
  inherited;
end;

function TD3SwfIntro.GetOnSound: TSwfSoundEvent;
begin
  Result := FMovie.OnSound;
end;

procedure TD3SwfIntro.SetOnSound(const Value: TSwfSoundEvent);
begin
  FMovie.OnSound := Value;
end;

procedure TD3SwfIntro.Ignore(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
end;

procedure TD3SwfIntro.PlayVo(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  { idIntroVOStart }
  if FVoStarted then
    Exit;
  FVoStarted := True;
  WritelnLog('Doom3SwfIntro', 'Intro voice %s', [VoiceSound]);
  FMovie.PlaySound(VoiceSound);
end;

function TD3SwfIntro.Load(const AGameType: Integer): Boolean;
const
  { startIntro: the movies call it, Doom 3 BFG doesn't define it }
  Natives: array [0..5] of String = ('inhibitControl', 'useInhibit', 'playSound', 'stopSounds',
    'precacheSound', 'startIntro');
var
  Texts: array of String;
  Delay, I: Integer;
  N, MatName: String;
  L: TLine;
  Mat: TD3Material;
begin
  FGameType := AGameType;
  for N in Natives do
    FMovie.SetNative(N, @Ignore);
  if FGameType = 0 then
    FMovie.SetNative('playVo', @PlayVo)
  else
    FMovie.SetNative('playVo', @Ignore);
  Result := FMovie.Load(SwfIntroMovie(FGameType));
  if not Result then
    Exit;
  case FGameType of
    1:
      begin
        Texts := [D3LangString('#str_00100870'), D3LangString('#str_00100854'),
          D3LangString('#str_00100879'), D3LangString('#str_00100855'),
          D3LangString('#str_00100890'), D3LangString('#str_00100856')];
        Delay := 40;
        MatName := 'gui/intro/marsflyby';
      end;
    2:
      begin
        Texts := [Lang(['#str_00200071', '#str_00200072', '#str_00200073'], #10)];
        Delay := 60;
        MatName := '';
      end;
    else
      begin
        Texts := [Lang(['#str_04052', '#str_04053']), Lang(['#str_04054', '#str_04055']),
          D3LangString('#str_03012'), D3LangString('#str_04056'), D3LangString('#str_04057'),
          Lang(['#str_04058', '#str_04059']), Lang(['#str_04060', '#str_04061'])];
        Delay := 50;
        MatName := 'gui/intro/introloop';
      end;
  end;
  for I := 0 to High(Texts) do
  begin
    L := TLine.Create;
    FLines.Add(L);
    L.Index := I;
    L.FadeStart := -1;
    L.Sprite := FMovie.Nested(['info' + IntToStr(I)]);
    L.Text := FMovie.NestedText(['info' + IntToStr(I), 'txtInfo', 'txtVal']);
    if L.Text <> nil then
    begin
      L.Text.SetText(Texts[I]);
      L.Text.SetStrokeInfo(True);
      L.Text.Paragraph := True;
      L.Text.RenderDelay := Delay;
      L.Text.Generating := False;
      L.Text.SoundClip := TypeSound;
      L.LineCount := Max(1, L.Text.LineCount);
    end;
    if (L.Sprite <> nil) and (L.Text <> nil) then
    begin
      L.Sprite.Tag := L;
      L.Sprite.OnEnterFrame := @EnterFrame;
    end else
      WritelnWarning('Doom3SwfIntro', 'Intro "%s" has no info%d text', [SwfIntroMovie(FGameType), I]);
  end;
  { the video behind the texts ("intro/img"), from its start }
  FImg := FMovie.Nested(['intro', 'img']);
  FVideoFile := '';
  if MatName <> '' then
  begin
    Mat := Decls.Material(MatName);
    if (Mat <> nil) and (Mat.VideoMap <> '') then
    begin
      FVideoFile := Mat.VideoMap;
      FVideoLoop := Mat.VideoLoop;
    end;
  end;
  FVideoTime := 0;
  UpdateVideo;
  WritelnLog('Doom3SwfIntro', 'Intro "%s": %d texts, video "%s"',
    [SwfIntroMovie(FGameType), FLines.Count, FVideoFile]);
end;

procedure TD3SwfIntro.UpdateVideo;
var
  V: TD3Video;
begin
  if (FImg = nil) or (FVideoFile = '') then
    Exit;
  V := RoqVideo(FVideoFile);
  if V = nil then
    Exit;
  { a video that doesn't loop stays on its last frame }
  if FVideoLoop then
    V.SeekTime(FVideoTime, True)
  else
    V.SeekTime(Min(FVideoTime, Max(0, V.Duration - 0.001)), False);
  FImg.SetMaterial(V.Image);
end;

procedure TD3SwfIntro.Activate(const Index: Integer);
var
  Sp: TSwfSpriteInstance;
begin
  if (Index < 0) or (Index >= FLines.Count) then
    Exit;
  Sp := FLines[Index].Sprite;
  if (Sp <> nil) and (Sp.CurrentFrame <> Sp.FindFrame('active')) then
    Sp.StopFrame('active');
end;

procedure TD3SwfIntro.Finish;
begin
  if FDone then
    Exit;
  FDone := True;
  WritelnLog('Doom3SwfIntro', 'Intro "%s" done (%.1f s)', [SwfIntroMovie(FGameType), FMovie.Clock]);
end;

procedure TD3SwfIntro.EnterFrame(const Sprite: TSwfSpriteInstance);
var
  L, Next: TLine;
  NewY, Alpha, Now: Double;
  E: TSwfDisplay;
begin
  L := TLine(Sprite.Tag);
  if (L = nil) or (Sprite.CurrentFrame = 1) or FDone then
    Exit;
  Now := FMovie.Clock;
  if not L.Started then
  begin
    { idIntroTextUpdate: the text types itself from now }
    L.Started := True;
    L.Text.TriggerGenerate := True;
    L.Text.ParagraphText(Round(Now * 1000));
    Exit;
  end;
  { the typing goes on without a draw too }
  L.Text.ParagraphText(Round(Now * 1000));
  if L.Text.Generating then
    Exit;
  case FGameType of
    1:
      begin
        { the lines in pairs: the date (even), then its text }
        if (not Sprite.Visible) or ((L.Index + 1) mod 2 = 0) or (L.Index + 1 >= FLines.Count) then
          Exit;
        Next := FLines[L.Index + 1];
        if Next.Sprite.CurrentFrame <> Next.Sprite.FindFrame('active') then
        begin
          Activate(L.Index + 1);
          Exit;
        end;
        if (not Next.Sprite.Visible) or (not Next.Started) or Next.Text.Generating then
          Exit;
        if L.FadeStart < 0 then
        begin
          L.FadeStart := Now;
          Exit;
        end;
        if Now - L.FadeStart >= FadeSeconds then
        begin
          Next.Sprite.SetVisible(False);
          Sprite.SetVisible(False);
          if L.Index + 2 < FLines.Count then
            Activate(L.Index + 2)
          else
            Finish;
        end else
        begin
          Alpha := 1 - (Now - L.FadeStart) / FadeSeconds;
          Next.Sprite.SetAlpha(Alpha);
          Sprite.SetAlpha(Alpha);
        end;
      end;
    2:
      begin
        if L.FadeStart < 0 then
        begin
          L.FadeStart := Now;
          Exit;
        end;
        Alpha := 1 - (Now - L.FadeStart) / FadeSeconds;
        if Alpha <= 0 then
        begin
          Sprite.SetVisible(False);
          Finish;
        end else
          Sprite.SetAlpha(Alpha);
      end;
    else
      begin
        { up the screen, the next line once there is room }
        E := Sprite.Entry;
        if E = nil then
          Exit;
        NewY := E.Matrix.TY - ScrollStep;
        if NewY <= ScrollGone - L.LineCount * ScrollLine then
        begin
          if Sprite.Visible then
          begin
            Sprite.SetVisible(False);
            if L.Index + 1 >= FLines.Count then
              Finish;
          end;
        end else
        if NewY <= ScrollNext - L.LineCount * ScrollLine then
        begin
          Activate(L.Index + 1);
          Alpha := 1;
          if NewY <= ScrollFade then
            Alpha := (NewY - ScrollGone) / (ScrollFade - ScrollGone);
          Sprite.SetAlpha(Alpha);
          Sprite.SetYPos(NewY);
        end else
        begin
          Sprite.SetYPos(NewY);
          Sprite.SetAlpha(1);
        end;
      end;
  end;
end;

procedure TD3SwfIntro.Update(const Seconds: Single);
begin
  if FDone then
    Exit;
  FMovie.Update(Seconds);
  FVideoTime := FVideoTime + Seconds;
  UpdateVideo;
end;

procedure TD3SwfIntro.Skip;
begin
  if FDone then
    Exit;
  FSkipped := True;
  WritelnLog('Doom3SwfIntro', 'Intro skipped');
  Finish;
end;

function TD3SwfIntro.Describe: String;
var
  L: TLine;
  Shown: Integer;
begin
  Shown := 0;
  for L in FLines do
    if L.Started then
      Inc(Shown);
  Result := Format('intro %d, %d of %d texts started, %.1f s%s%s',
    [FGameType, Shown, FLines.Count, FMovie.Clock, Iff(FVoStarted, ', voice', ''),
     Iff(FDone, ', done', '')]);
end;

end.
