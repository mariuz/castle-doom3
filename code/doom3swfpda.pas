{
  Copyright 2026 Castle Doom 3 developers.

  This program is free software; you can redistribute it and/or modify it
  under the terms of the GNU General Public License as published by the Free
  Software Foundation; either version 2 of the License, or (at your option)
  any later version.

  Doom 3 BFG's PDA: its Flash movie generated/swf/pda.bswf (Doom3Swf)
  driven by the game, after idMenuHandler_PDA and its screens in the Doom 3
  BFG source (neo/d3xp/menus: MenuHandler_PDA, MenuScreen_PDA_UserData,
  _UserEmails, _VideoDisks, _Inventory and their widgets): the nav bar,
  the PDA list, the user data with objectives and audio logs, the emails,
  the video disks and the weapons carousel; screen changes play the
  screens' rollOn / rollOff frames, list items their selecting / up /
  over / out frames.
}
unit Doom3SwfPda;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleImages, CastleKeysMouse,
  Doom3Swf, Doom3World;

type
  TD3SwfPda = class
  strict private
    type
      { what a mouse target sprite does (its Tag) }
      TTarget = class
        Code: Integer;
      end;
    const
      ScreenNames: array [0..3] of String = ('menuData', 'menuEmail', 'menuVideo', 'menuItems');
      TrSimple = 0;
      TrAdvance = 1;
      TrBack = 2;
      TrForce = 3;
      KindNav = 1;
      KindPda = 2;
      KindAudio = 3;
      KindInbox = 4;
      KindVideo = 5;
      KindItem = 6;
      PdaSlots = 15;
      AudioSlots = 3;
      InboxSlots = 7;
      VideoSlots = 5;
      ItemSlots = 9;
    var
      FMovie: TD3Swf;
      FGame: TD3Game;
      FTargets: specialize TObjectDictionary<Integer, TTarget>;
      FItemStates: specialize TDictionary<Integer, String>;
      FActive, FNext, FTransition: Integer;
      FActivated, FClosing, FClosed: Boolean;
      FWait: Single;
      FPda, FPrevPda: Integer;
      FAudioFocus, FPlayingAudio: Integer;
      FEmailFocus, FEmailOffset: Integer;
      FReading: Boolean;
      FVideoFocus, FVideoOffset, FActiveVideo: Integer;
      FItemView: Integer;
      FItemMove, FMoveDir: Integer;
      FMoveWait: Single;
      FHover, FPress: Integer;
      FLocation: String;
      FDirty: Boolean;
      FRefresh: Single;
      FVideoImage: TCastleImage;
      FWeapons: array of Integer;
    procedure ActivateMenus(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure ClosePda(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure RefreshCarousel(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure Ignore(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure GetPlatform(const Movie: TD3Swf; const Args: TSwfValueArray);
    function Target(const Code: Integer): TTarget;
    procedure Bind(const Sp: TSwfSpriteInstance; const Code: Integer);
    function SpriteForCode(const Code: Integer): TSwfSpriteInstance;
    function Sprite(const Path: array of String): TSwfSpriteInstance;
    procedure SetTxt(const Sp: TSwfSpriteInstance; const Path: array of String; const S: String);
    function HasLabel(const Sp: TSwfSpriteInstance; const LabelName: String): Boolean;
    procedure PlayLabel(const Sp: TSwfSpriteInstance; const LabelName: String);
    procedure ShowWidget(const Sp: TSwfSpriteInstance);
    procedure ItemState(const Sp: TSwfSpriteInstance; const Code: Integer; const Focused, Disabled: Boolean);
    procedure ShowScreen(const Index, Transition: Integer);
    procedure HideScreen(const Index, Transition: Integer);
    procedure SetNext(const Index, Transition: Integer);
    function EmailNames: TStringList;
    procedure UpdateNav;
    procedure UpdatePdaList;
    procedure UpdateUserData;
    procedure UpdateEmails;
    procedure UpdateVideos;
    procedure UpdateItems;
    procedure ShowEmail(const Show: Boolean);
    procedure PlayAudio(const Index: Integer);
    procedure ToggleVideo(const Index: Integer);
    procedure MoveCarousel(const Dir: Integer);
    procedure Equip;
    procedure Action(const Code: Integer);
    procedure Scroll(const Dir: Integer; const Second: Boolean);
    procedure PressFocused;
    procedure GoBack;
    procedure Tab(const Dir: Integer);
  public
    constructor Create;
    destructor Destroy; override;
    { generated/swf/pda.bswf; False when the data hasn't it }
    function Load(const Path: String = 'generated/swf/pda.bswf'): Boolean;
    { idMenuHandler_PDA::ActivateMenu(true): the movie from its start }
    procedure Open(const Game: TD3Game);
    { the screens roll off, then Closed }
    procedure RequestClose;
    { Location: the player's location name (the personal PDA's) }
    procedure Update(const Game: TD3Game; const Seconds: Single; const Location: String);
    { the mouse at X, Y (pixels from the top left of a Width x Height
      screen); Down: the left button }
    procedure Mouse(const X, Y: Single; const Width, Height: Integer; const Down: Boolean);
    { a key pressed; False when the PDA doesn't use it }
    function Key(const K: TKey): Boolean;
    { the screen shown: 0 data, 1 emails, 2 videos, 3 items; -1 none }
    property Active: Integer read FActive;
    property Closed: Boolean read FClosed;
    property Movie: TD3Swf read FMovie;
    { the playing video's frame (its pixels change every frame) or nil }
    property VideoImage: TCastleImage read FVideoImage;
    { the focused PDA (0 the player's), email, video }
    property PdaIndex: Integer read FPda;
    property Reading: Boolean read FReading;
    { a click on the nav tab of a screen, a list's item: as the mouse }
    procedure SelectScreen(const Index: Integer);
    procedure SelectPda(const Index: Integer);
    procedure SelectEmail(const Index: Integer);
    procedure SelectVideo(const Index: Integer);
    procedure SelectAudio(const Index: Integer);
    { the log line of what is shown }
    function Describe: String;
  end;

implementation

uses
  Math, CastleLog, CastleUtils,
  Doom3Decls, Doom3Pda, Doom3Roq;

constructor TD3SwfPda.Create;
begin
  inherited Create;
  FMovie := TD3Swf.Create;
  FTargets := specialize TObjectDictionary<Integer, TTarget>.Create([doOwnsValues]);
  FItemStates := specialize TDictionary<Integer, String>.Create;
  FActive := -1;
  FNext := -1;
  FHover := -1;
  FPress := -1;
  FActiveVideo := -1;
  FPlayingAudio := -1;
end;

destructor TD3SwfPda.Destroy;
begin
  FreeAndNil(FMovie);
  FreeAndNil(FTargets);
  FreeAndNil(FItemStates);
  inherited;
end;

function TD3SwfPda.Load(const Path: String): Boolean;
begin
  { the natives before the load: the first frame's actions call them }
  FMovie.SetNative('activateMenus', @ActivateMenus);
  FMovie.SetNative('updateMenuDisplay', @Ignore);
  FMovie.SetNative('closePDA', @ClosePda);
  FMovie.SetNative('refreshInfoBox', @Ignore);
  FMovie.SetNative('refreshCarousel', @RefreshCarousel);
  { idSWF's built-ins: PC (2) for the prompts' frames }
  FMovie.SetNative('getPlatform', @GetPlatform);
  FMovie.SetNative('getTruePlatform', @GetPlatform);
  FMovie.SetNative('inhibitControl', @Ignore);
  FMovie.SetNative('useInhibit', @Ignore);
  FMovie.SetNative('playSound', @Ignore);
  FMovie.SetNative('stopSounds', @Ignore);
  FMovie.SetNative('precacheSound', @Ignore);
  Result := FMovie.Load(Path);
end;

procedure TD3SwfPda.ActivateMenus(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  { idMenuHandler_PDA::TriggerMenu: the first screen }
  if not FActivated and not FClosing then
  begin
    FActivated := True;
    SetNext(0, TrForce);
  end;
end;

procedure TD3SwfPda.ClosePda(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  if FClosing then
    FClosed := True;
end;

procedure TD3SwfPda.RefreshCarousel(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  { idMenuWidget_Carousel's refreshCarousel: the animation is over }
  if FMoveDir <> 0 then
  begin
    FItemView := FItemView + FMoveDir;
    FMoveDir := 0;
    FDirty := True;
  end;
end;

procedure TD3SwfPda.Ignore(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
end;

procedure TD3SwfPda.GetPlatform(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  Movie.NativeResult := SwfValNum(2);
end;

function TD3SwfPda.Target(const Code: Integer): TTarget;
begin
  if not FTargets.TryGetValue(Code, Result) then
  begin
    Result := TTarget.Create;
    Result.Code := Code;
    FTargets.Add(Code, Result);
  end;
end;

procedure TD3SwfPda.Bind(const Sp: TSwfSpriteInstance; const Code: Integer);
begin
  if Sp = nil then
    Exit;
  Sp.MouseTarget := True;
  Sp.Tag := Target(Code);
end;

function TD3SwfPda.SpriteForCode(const Code: Integer): TSwfSpriteInstance;
var
  I: Integer;
begin
  Result := nil;
  I := Code mod 100;
  case Code div 100 of
    KindPda: Result := Sprite(['pda_persons', 'info', 'list', 'item' + IntToStr(I)]);
    KindAudio: Result := Sprite(['menuData', 'info', 'audioFiles', 'info', 'options', 'item' + IntToStr(I)]);
    KindInbox: Result := Sprite(['menuEmail', 'info', 'inbox', 'info', 'options', 'item' + IntToStr(I)]);
    KindVideo: Result := Sprite(['menuVideo', 'info', 'videoList', 'options', 'item' + IntToStr(I)]);
    KindItem: Result := Sprite(['menuItems', 'info', 'options', 'item' + IntToStr(I)]);
  end;
end;

function TD3SwfPda.Sprite(const Path: array of String): TSwfSpriteInstance;
begin
  Result := FMovie.Nested(Path);
end;

{ Doom 3's color escapes ("^5Personal^0") left out, like idSWF's text }
function StripColors(const S: String): String;
var
  I: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '^') and (I < Length(S)) and (S[I + 1] in ['0'..'9']) then
    begin
      Inc(I, 2);
      Continue;
    end;
    Result := Result + S[I];
    Inc(I);
  end;
end;

procedure TD3SwfPda.SetTxt(const Sp: TSwfSpriteInstance; const Path: array of String; const S: String);
var
  T: TSwfTextInstance;
  Shown: String;
begin
  if Sp = nil then
    Exit;
  T := Sp.NestedText(Path);
  if T = nil then
    Exit;
  if Pos('^', S) > 0 then
    Shown := StripColors(S)
  else
    Shown := S;
  if T.Text <> Shown then
    T.SetText(Shown);
end;

function TD3SwfPda.HasLabel(const Sp: TSwfSpriteInstance; const LabelName: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  if (Sp = nil) or (Sp.Def = nil) then
    Exit;
  for I := 0 to High(Sp.Def.LabelNames) do
    if SameText(Sp.Def.LabelNames[I], LabelName) then
      Exit(True);
end;

procedure TD3SwfPda.PlayLabel(const Sp: TSwfSpriteInstance; const LabelName: String);
begin
  if HasLabel(Sp, LabelName) then
    Sp.PlayFrame(LabelName);
end;

procedure TD3SwfPda.ShowWidget(const Sp: TSwfSpriteInstance);
begin
  { idMenuWidget::Show: visible, then its rollOn }
  if Sp = nil then
    Exit;
  Sp.SetVisible(True);
  PlayLabel(Sp, 'rollOn');
end;

procedure TD3SwfPda.ItemState(const Sp: TSwfSpriteInstance; const Code: Integer;
  const Focused, Disabled: Boolean);
var
  Old, New_: String;
begin
  { idMenuWidget_Button::Update: selecting / sel_up when the focus comes,
    unselecting / up when it goes, disabled }
  if Sp = nil then
    Exit;
  if not FItemStates.TryGetValue(Code, Old) then
    Old := '';
  if Disabled then
    New_ := 'disabled'
  else
  if Focused then
  begin
    if (Old = 'selecting') or (Old = 'sel_up') then
      New_ := Old
    else
      New_ := 'selecting';
  end else
  if (Old = 'selecting') or (Old = 'sel_up') then
    New_ := 'unselecting'
  else
  if Old = 'unselecting' then
    New_ := Old
  else
    New_ := 'up';
  if New_ = Old then
    Exit;
  FItemStates.AddOrSetValue(Code, New_);
  if (New_ = 'up') and (Old = '') then
    Sp.StopFrame(1)
  else
    PlayLabel(Sp, New_);
end;

procedure TD3SwfPda.Open(const Game: TD3Game);
const
  Prompts: array [0..5] of String = ('joy1', 'joy2', 'joy3', 'joy4', 'joy10', 'tab');
var
  N: String;
  Sp: TSwfSpriteInstance;
begin
  FGame := Game;
  { idSWF::Activate: the movie from its start }
  FMovie.Restart;
  FItemStates.Clear;
  FActive := -1;
  FNext := -1;
  FActivated := False;
  FClosing := False;
  FClosed := False;
  FWait := 0;
  FPda := 0;
  FPrevPda := -1;
  FAudioFocus := 0;
  FEmailFocus := 0;
  FEmailOffset := 0;
  FReading := False;
  FVideoFocus := 0;
  FVideoOffset := 0;
  FActiveVideo := -1;
  FPlayingAudio := -1;
  FVideoImage := nil;
  FItemView := 0;
  FItemMove := 0;
  FMoveDir := 0;
  FHover := -1;
  FPress := -1;
  FDirty := True;
  { the command bar's prompts: empty on PC (the keys work without them) }
  for N in Prompts do
  begin
    Sp := Sprite(['prompts', N]);
    if Sp <> nil then
      Sp.SetVisible(False);
  end;
  { the handler's own widgets: the nav bar and the PDA list's scrollbar }
  ShowWidget(Sprite(['navBar']));
  UpdateNav;
  UpdatePdaList;
end;

procedure TD3SwfPda.RequestClose;
const
  Frames: array [0..2] of String = ('navBar', 'background', '_fullScreen');
var
  N: String;
begin
  if FClosing then
    Exit;
  FClosing := True;
  FWait := 0;
  { idMenuHandler_PDA::Update with no next screen }
  if FActive >= 0 then
    HideScreen(FActive, TrAdvance);
  for N in Frames do
    PlayLabel(Sprite([N]), 'rollOff');
  FActive := -1;
  FNext := -1;
  if FGame <> nil then
    FGame.StopPdaSound;
  FActiveVideo := -1;
  FPlayingAudio := -1;
  FVideoImage := nil;
end;

procedure TD3SwfPda.SetNext(const Index, Transition: Integer);
begin
  FNext := Index;
  FTransition := Transition;
end;

procedure TD3SwfPda.ShowScreen(const Index, Transition: Integer);
var
  Sp: TSwfSpriteInstance;
begin
  Sp := Sprite([ScreenNames[Index]]);
  if Sp = nil then
    Exit;
  Sp.SetVisible(True);
  case Transition of
    TrSimple: PlayLabel(Sp, 'rollOn');
    TrAdvance: PlayLabel(Sp, 'rollOnFront');
    else PlayLabel(Sp, 'rollOnBack');
  end;
  { the PDA list goes with the data and email screens }
  if (Index <= 1) and not ((FActive = 0) or (FActive = 1)) then
    ShowWidget(Sprite(['pda_persons']));
  if Index = 1 then
  begin
    FReading := False;
    Sp := Sprite(['menuEmail', 'info', 'inbox']);
    if Sp <> nil then
      Sp.StopFrame(1);
    Sp := Sprite(['menuEmail', 'info', 'email']);
    if Sp <> nil then
      Sp.StopFrame(1);
  end;
  if Index = 0 then
    FPrevPda := -1;
  if Index = 3 then
  begin
    FItemView := 0;
    FMoveDir := 0;
    FItemMove := 0;
    Sp := Sprite(['menuItems', 'info', 'options']);
    if Sp <> nil then
      Sp.StopFrame(1);
  end;
  FItemStates.Clear;
  FDirty := True;
end;

procedure TD3SwfPda.HideScreen(const Index, Transition: Integer);
var
  Sp: TSwfSpriteInstance;
begin
  Sp := Sprite([ScreenNames[Index]]);
  if Sp = nil then
    Exit;
  case Transition of
    TrSimple: PlayLabel(Sp, 'rollOff');
    TrAdvance: PlayLabel(Sp, 'rollOffBack');
    else PlayLabel(Sp, 'rollOffFront');
  end;
  if (Index <= 1) and not ((FNext = 0) or (FNext = 1)) then
    PlayLabel(Sprite(['pda_persons']), 'rollOff');
  if Index = 2 then
  begin
    { leaving the videos stops the one playing }
    if FActiveVideo >= 0 then
      FGame.StopPdaSound;
    FActiveVideo := -1;
    FVideoImage := nil;
  end;
end;

function TD3SwfPda.EmailNames: TStringList;
var
  Pda: TD3PdaDecl;
  I: Integer;
begin
  Result := TStringList.Create;
  if (FGame = nil) or (FPda < 0) or (FPda >= FGame.Pdas.Count) then
    Exit;
  Pda := PdaDecl(FGame.Pdas[FPda]);
  if Pda = nil then
    Exit;
  Result.AddStrings(Pda.Emails);
  { the personal PDA also has the emails given later (target_giveemail) }
  if FPda = 0 then
    for I := 0 to FGame.Emails.Count - 1 do
      if Result.IndexOf(FGame.Emails[I]) < 0 then
        Result.Add(FGame.Emails[I]);
end;

procedure TD3SwfPda.UpdateNav;
const
  Headings: array [0..3] of String = ('#str_04190', '#str_01442', '#str_01440', '#str_01414');
  Slots: array [0..5] of String = ('optionLeft0', 'optionLeft1', 'optionLeft2', 'optionRight0', 'optionRight1', 'optionRight2');
var
  Options, Sp: TSwfSpriteInstance;
  I, Focus, Left, Right: Integer;
  Pos: Single;
  T: TSwfTextInstance;
  Txt: String;
  N: String;
begin
  { idMenuWidget_NavBar::Update and PrepareListElement }
  Options := Sprite(['navBar', 'options']);
  if Options = nil then
    Exit;
  for N in Slots do
  begin
    Sp := Options.Nested([N]);
    if Sp <> nil then
      Sp.SetVisible(False);
  end;
  Focus := Max(FActive, Max(FNext, 0));
  if FNext >= 0 then
    Focus := FNext;
  Pos := 40;
  Left := 0;
  Right := 0;
  for I := 0 to 3 do
  begin
    if I < Focus then
    begin
      Sp := Options.Nested(['optionLeft' + IntToStr(Left)]);
      Inc(Left);
    end else
    if I > Focus then
    begin
      Sp := Options.Nested(['optionRight' + IntToStr(Right)]);
      Inc(Right);
    end else
      Sp := Options.Nested(['option']);
    if Sp = nil then
      Continue;
    Sp.SetVisible(True);
    Bind(Sp, KindNav * 100 + I);
    Txt := D3LangString(Headings[I]);
    T := Sp.NestedText(['txtVal']);
    if T = nil then
      Continue;
    if T.Text <> Txt then
      T.SetText(Txt);
    T.SetStrokeInfo(True, 0.7, 1.25);
    if I < Focus then
    begin
      Pos := Pos + T.TextLength;
      Sp.SetXPos(Pos);
      Pos := Pos + 20;
    end else
    begin
      Sp.SetXPos(Pos);
      if I = Focus then
      begin
        Pos := Pos + T.TextLength + 75;
        if Sp.Nested(['backing']) <> nil then
          Sp.Nested(['backing']).SetXPos(T.TextLength + 53);
      end else
        Pos := Pos + T.TextLength + 25;
    end;
  end;
end;

procedure TD3SwfPda.UpdatePdaList;
var
  I: Integer;
  Item: TSwfSpriteInstance;
  Pda: TD3PdaDecl;
begin
  if FGame = nil then
    Exit;
  for I := 0 to PdaSlots - 1 do
  begin
    Item := Sprite(['pda_persons', 'info', 'list', 'item' + IntToStr(I)]);
    if Item = nil then
      Continue;
    if I >= FGame.Pdas.Count then
    begin
      Item.SetVisible(False);
      Continue;
    end;
    Item.SetVisible(True);
    Pda := PdaDecl(FGame.Pdas[I]);
    if Pda <> nil then
      SetTxt(Item, ['label0', 'txtVal'], D3LangString(Pda.PdaName))
    else
      SetTxt(Item, ['label0', 'txtVal'], FGame.Pdas[I]);
    Bind(Item, KindPda * 100 + I);
    ItemState(Item, KindPda * 100 + I, I = FPda, False);
  end;
end;

procedure TD3SwfPda.UpdateUserData;
var
  Pda: TD3PdaDecl;
  Data, Mission, Info, Audio, Item, Img: TSwfSpriteInstance;
  Sec: String;
  I, N, Start: Integer;
  O: TD3Objective;
  AudioDecl_: TD3AudioDecl;
begin
  if (FGame = nil) or (FPda >= FGame.Pdas.Count) then
    Exit;
  Pda := PdaDecl(FGame.Pdas[FPda]);
  if Pda = nil then
    Exit;
  { idMenuWidget_PDA_UserData }
  Data := Sprite(['menuData', 'info', 'pdaData']);
  if Data <> nil then
  begin
    if FPda = 0 then
    begin
      SetTxt(Data, ['txtName'], 'Player');
      SetTxt(Data, ['txtLocHeading'], D3LangString('#str_02516'));
      if FLocation <> '' then
        SetTxt(Data, ['txtLocation'], FLocation)
      else
        SetTxt(Data, ['txtLocation'], D3LangString('#str_02911'));
    end else
    begin
      SetTxt(Data, ['txtName'], D3LangString(Pda.FullName));
      SetTxt(Data, ['txtLocHeading'], D3LangString('#str_02515'));
      SetTxt(Data, ['txtLocation'], D3LangString(Pda.Post));
    end;
    SetTxt(Data, ['txtId'], Pda.Id);
    SetTxt(Data, ['txtRank'], D3LangString(Pda.Title));
    Sec := D3LangString(Pda.Security);
    if Sec = '' then
      Sec := D3LangString('#str_00066');
    SetTxt(Data, ['txtClearance'], Sec);
  end;

  { the objectives (the player's own PDA) or the audio logs (another's) }
  Mission := Sprite(['menuData', 'info', 'missionInfo']);
  Audio := Sprite(['menuData', 'info', 'audioFiles']);
  if FPda <> FPrevPda then
  begin
    if FPda = 0 then
    begin
      PlayLabel(Mission, 'rollOn');
      PlayLabel(Audio, 'rollOff');
    end else
    if (FPrevPda <= 0) or ((Audio <> nil) and (Audio.CurrentFrame <= 2)) then
    begin
      PlayLabel(Audio, 'rollOn');
      if FPrevPda = 0 then
        PlayLabel(Mission, 'rollOff');
    end;
    if (FPrevPda = -1) and (FPda <> 0) then
      PlayLabel(Mission, 'rollOff');
    FPrevPda := FPda;
    FAudioFocus := 0;
  end;

  { idMenuWidget_PDA_Objective }
  if Mission <> nil then
  begin
    Info := Mission.Nested(['info']);
    if Info <> nil then
    begin
      N := FGame.ObjectiveCount;
      Info.StopFrame(Min(N, 2) + 1);
      Start := Ord(N > 1);
      for I := 0 to Min(N, 2) - 1 do
      begin
        O := FGame.Objective(N - 1 - I);
        Item := Info.Nested(['obj' + IntToStr(Start - I)]);
        if Item <> nil then
        begin
          SetTxt(Item, ['txtVal'], D3LangString(O.Title));
          if Item.Nested(['sel']) <> nil then
            Item.Nested(['sel']).SetVisible(I = 0);
        end;
        if I = 0 then
          SetTxt(Info, ['txtDesc'], D3LangString(O.Text));
        Img := Info.Nested(['objImg', 'img']);
        if Img <> nil then
        begin
          Img.SetVisible(O.Screenshot <> '');
          if O.Screenshot <> '' then
            Img.SetMaterial(SwfMaterialImage(O.Screenshot));
        end;
      end;
      if FGame.MissionObjective <> '' then
        SetTxt(Info, ['txtObj'], D3LangString(FGame.MissionObjective))
      else
        SetTxt(Info, ['txtObj'], D3LangString('#str_02526'));
    end;
  end;

  { idMenuWidget_PDA_AudioFiles }
  if (Audio <> nil) and (FPda <> 0) then
  begin
    SetTxt(Audio, ['info', 'txtOwner'], D3LangString('#str_04203') + ': ' + D3LangString(Pda.FullName));
    for I := 0 to AudioSlots - 1 do
    begin
      Item := Audio.Nested(['info', 'options', 'item' + IntToStr(I)]);
      if Item = nil then
        Continue;
      if (Pda.Audios.Count = 0) and (I = 0) then
      begin
        Item.SetVisible(True);
        SetTxt(Item, ['label0', 'txtVal'], D3LangString('#str_04168'));
        ItemState(Item, KindAudio * 100 + I, False, True);
        Continue;
      end;
      if I >= Pda.Audios.Count then
      begin
        Item.SetVisible(False);
        Continue;
      end;
      Item.SetVisible(True);
      AudioDecl_ := AudioDecl(Pda.Audios[I]);
      if AudioDecl_ <> nil then
        SetTxt(Item, ['label0', 'txtVal'], D3LangString(AudioDecl_.AudioName));
      Bind(Item, KindAudio * 100 + I);
      ItemState(Item, KindAudio * 100 + I, I = FAudioFocus, False);
    end;
  end;
end;

procedure TD3SwfPda.UpdateEmails;
var
  Names: TStringList;
  Inbox, View, Item: TSwfSpriteInstance;
  Pda: TD3PdaDecl;
  Email: TD3EmailDecl;
  I, K: Integer;
begin
  if (FGame = nil) or (FPda >= FGame.Pdas.Count) then
    Exit;
  Pda := PdaDecl(FGame.Pdas[FPda]);
  Names := EmailNames;
  try
    Inbox := Sprite(['menuEmail', 'info', 'inbox']);
    if Inbox <> nil then
    begin
      { idMenuWidget_PDA_EmailInbox }
      if FPda = 0 then
        SetTxt(Inbox, ['info', 'heading', 'txtOwner'], D3LangString('#str_01474') + ': Player')
      else
      if Pda <> nil then
        SetTxt(Inbox, ['info', 'heading', 'txtOwner'], D3LangString(Pda.FullName));
      for I := 0 to InboxSlots - 1 do
      begin
        Item := Inbox.Nested(['info', 'options', 'item' + IntToStr(I)]);
        if Item = nil then
          Continue;
        K := FEmailOffset + I;
        if K >= Names.Count then
        begin
          Item.SetVisible(False);
          Continue;
        end;
        Item.SetVisible(True);
        Email := EmailDecl(Names[K]);
        if Email <> nil then
        begin
          SetTxt(Item, ['label0', 'txtVal'], D3LangString(Email.From));
          SetTxt(Item, ['label1', 'txtVal'], D3LangString(Email.Subject));
          SetTxt(Item, ['label2', 'txtVal'], D3LangString(Email.Date));
        end;
        Bind(Item, KindInbox * 100 + I);
        ItemState(Item, KindInbox * 100 + I, K = FEmailFocus, False);
      end;
    end;
    { the email read (idMenuWidget_InfoBox) }
    View := Sprite(['menuEmail', 'info', 'email']);
    if (View <> nil) and (FEmailFocus >= 0) and (FEmailFocus < Names.Count) then
    begin
      Email := EmailDecl(Names[FEmailFocus]);
      if Email <> nil then
      begin
        SetTxt(View, ['info', 'heading', 'txtVal'], D3LangString(Email.Subject));
        SetTxt(View, ['info', 'txtBody'], D3LangString(Email.Text));
      end;
    end;
  finally
    Names.Free;
  end;
end;

procedure TD3SwfPda.UpdateVideos;
var
  List, Details, Item, Img: TSwfSpriteInstance;
  Video: TD3VideoDecl;
  I, K: Integer;
  Mat: TD3Material;
  V: TD3Video;
begin
  if FGame = nil then
    Exit;
  List := Sprite(['menuVideo', 'info', 'videoList']);
  if List <> nil then
    for I := 0 to VideoSlots - 1 do
    begin
      Item := List.Nested(['options', 'item' + IntToStr(I)]);
      if Item = nil then
        Continue;
      K := FVideoOffset + I;
      if K >= FGame.Videos.Count then
      begin
        Item.SetVisible(False);
        Continue;
      end;
      Item.SetVisible(True);
      Video := VideoDecl(FGame.Videos[K]);
      if Video <> nil then
        SetTxt(Item, ['label0', 'txtVal'], D3LangString(Video.VideoName));
      Bind(Item, KindVideo * 100 + I);
      ItemState(Item, KindVideo * 100 + I, K = FVideoFocus, False);
    end;
  { idMenuWidget_PDA_VideoInfo and the screen's Update }
  Details := Sprite(['menuVideo', 'info', 'details']);
  if Details = nil then
    Exit;
  Video := nil;
  if (FVideoFocus >= 0) and (FVideoFocus < FGame.Videos.Count) then
    Video := VideoDecl(FGame.Videos[FVideoFocus]);
  if Video = nil then
  begin
    SetTxt(Details, ['txtName'], '');
    SetTxt(Details, ['txtInfo'], '');
    Exit;
  end;
  SetTxt(Details, ['txtName'], D3LangString(Video.VideoName));
  SetTxt(Details, ['txtInfo'], D3LangString(Video.Info));
  Img := Details.Nested(['video', 'img']);
  if Img = nil then
    Exit;
  FVideoImage := nil;
  if FActiveVideo = FVideoFocus then
  begin
    Mat := Decls.Material(Video.Video);
    V := nil;
    if (Mat <> nil) and (Mat.VideoMap <> '') then
      V := RoqVideo(Mat.VideoMap);
    if V <> nil then
    begin
      if RoqTime(Mat.VideoMap) >= V.Duration then
      begin
        { idMenuHandler_PDA::Update: the video ended }
        FActiveVideo := -1;
        Img.SetMaterial(SwfMaterialImage(Video.Preview));
        Exit;
      end;
      V.SeekTime(RoqTime(Mat.VideoMap), False);
      FVideoImage := V.Image;
      Img.SetMaterial(FVideoImage);
      Exit;
    end;
  end;
  Img.SetMaterial(SwfMaterialImage(Video.Preview));
end;

procedure TD3SwfPda.UpdateItems;
var
  Options, Item, Details: TSwfSpriteInstance;
  I, Slot, K: Integer;
  Def: TStringList;
  Icon: String;
begin
  if FGame = nil then
    Exit;
  { idMenuScreen_PDA_Inventory::ShowScreen: the weapons the player has
    whose weapon<N>_visible is set }
  SetLength(FWeapons, 0);
  for I := 0 to High(FGame.WeaponDefs) do
    if FGame.HasWeapon(I) and (FGame.WeaponDefs[I] <> '') and
       (FGame.PlayerDef.Values['weapon' + IntToStr(I) + '_visible'] <> '0') then
    begin
      SetLength(FWeapons, Length(FWeapons) + 1);
      FWeapons[High(FWeapons)] := I;
    end;
  Options := Sprite(['menuItems', 'info', 'options']);
  if Options <> nil then
    for I := 0 to ItemSlots - 1 do
    begin
      Item := Options.Nested(['item' + IntToStr(I)]);
      if Item = nil then
        Continue;
      { idMenuWidget_Carousel: item0..4 the view and on, 5..8 before it }
      if I <= 4 then
        K := FItemView + I
      else
        K := FItemView - (I - 4);
      if (K < 0) or (K > High(FWeapons)) then
      begin
        Item.SetVisible(False);
        Continue;
      end;
      Item.SetVisible(True);
      Def := Decls.EntityDef(FGame.WeaponDefs[FWeapons[K]]);
      Icon := '';
      if Def <> nil then
        Icon := Def.Values['hudIcon'];
      if Icon <> '' then
      begin
        if Item.Nested(['img']) <> nil then
          Item.Nested(['img']).SetMaterial(SwfMaterialImage(Icon));
        if Item.Nested(['imgTop']) <> nil then
          Item.Nested(['imgTop']).SetMaterial(SwfMaterialImage(Icon));
      end;
      Bind(Item, KindItem * 100 + I);
    end;
  if Sprite(['menuItems', 'info', 'dpad']) <> nil then
    Sprite(['menuItems', 'info', 'dpad']).SetVisible(False);
  Details := Sprite(['menuItems', 'info', 'details']);
  if Details = nil then
    Exit;
  Slot := -1;
  if (FItemView >= 0) and (FItemView <= High(FWeapons)) then
    Slot := FWeapons[FItemView];
  Def := nil;
  if Slot >= 0 then
    Def := Decls.EntityDef(FGame.WeaponDefs[Slot]);
  if Def <> nil then
  begin
    SetTxt(Details, ['info', 'heading', 'txtVal'], D3LangString(Def.Values['display_name']));
    SetTxt(Details, ['info', 'txtBody'], D3LangString(Def.Values['inv_desc']));
  end else
  begin
    SetTxt(Details, ['info', 'heading', 'txtVal'], '');
    SetTxt(Details, ['info', 'txtBody'], '');
  end;
end;

procedure TD3SwfPda.ShowEmail(const Show: Boolean);
begin
  { idMenuScreen_PDA_UserEmails::ShowEmail }
  if Show = FReading then
    Exit;
  FReading := Show;
  if Show then
  begin
    PlayLabel(Sprite(['pda_persons']), 'rollOff');
    PlayLabel(Sprite(['menuEmail', 'info', 'email']), 'rollOn');
    PlayLabel(Sprite(['menuEmail', 'info', 'inbox']), 'rollOff');
  end else
  begin
    PlayLabel(Sprite(['menuEmail', 'info', 'email']), 'rollOff');
    PlayLabel(Sprite(['menuEmail', 'info', 'inbox']), 'rollOn');
    ShowWidget(Sprite(['pda_persons']));
  end;
  FDirty := True;
end;

procedure TD3SwfPda.PlayAudio(const Index: Integer);
var
  Pda: TD3PdaDecl;
begin
  { idMenuHandler_PDA::PlayPDAAudioLog: the one playing stops }
  if (FGame = nil) or (FPda = 0) or (FPda >= FGame.Pdas.Count) then
    Exit;
  Pda := PdaDecl(FGame.Pdas[FPda]);
  if (Pda = nil) or (Index < 0) or (Index >= Pda.Audios.Count) then
    Exit;
  FAudioFocus := Index;
  if FPlayingAudio = Index then
  begin
    FGame.StopPdaSound;
    FPlayingAudio := -1;
  end else
  begin
    FGame.PlayPdaAudio(True, FGame.Pdas.Count - FPda, Index);
    FPlayingAudio := Index;
  end;
  FDirty := True;
end;

procedure TD3SwfPda.ToggleVideo(const Index: Integer);
var
  Video: TD3VideoDecl;
  Mat: TD3Material;
begin
  { idMenuScreen_PDA_VideoDisks::ToggleVideoDiskPlay }
  if (FGame = nil) or (Index < 0) or (Index >= FGame.Videos.Count) then
    Exit;
  FVideoFocus := Index;
  FGame.StopPdaSound;
  if FActiveVideo = Index then
  begin
    FActiveVideo := -1;
    FVideoImage := nil;
  end else
  begin
    Video := VideoDecl(FGame.Videos[Index]);
    if Video = nil then
      Exit;
    FActiveVideo := Index;
    Mat := Decls.Material(Video.Video);
    if (Mat <> nil) and (Mat.VideoMap <> '') then
      RoqResetTime(Mat.VideoMap);
    if Video.Audio <> '' then
      FGame.PlayPdaSound(Video.Audio);
    WritelnLog('Doom3SwfPda', 'PDA video %s (%s)', [Video.Name, Video.Video]);
  end;
  FDirty := True;
end;

procedure TD3SwfPda.MoveCarousel(const Dir: Integer);
var
  Options: TSwfSpriteInstance;
begin
  { idMenuWidget_Carousel::MoveToIndex: the left / right animation, then
    the movie's refreshCarousel steps the view }
  if FMoveDir <> 0 then
    Exit;
  if (FItemView + Dir < 0) or (FItemView + Dir > High(FWeapons)) then
    Exit;
  Options := Sprite(['menuItems', 'info', 'options']);
  FMoveDir := Dir;
  FMoveWait := 0;
  if Dir > 0 then
    PlayLabel(Options, 'right')
  else
    PlayLabel(Options, 'left');
end;

procedure TD3SwfPda.Equip;
begin
  { idMenuScreen_PDA_Inventory::EquipWeapon: the weapon, then the PDA closes }
  if (FMoveDir <> 0) or (FItemView < 0) or (FItemView > High(FWeapons)) then
    Exit;
  FGame.SelectWeapon(FWeapons[FItemView]);
  WritelnLog('Doom3SwfPda', 'PDA equips weapon %d (%s)', [FWeapons[FItemView], FGame.WeaponDefs[FWeapons[FItemView]]]);
  RequestClose;
end;

procedure TD3SwfPda.SelectScreen(const Index: Integer);
begin
  { PDA_SELECT_NAV }
  if FClosing or (Index < 0) or (Index > 3) then
    Exit;
  if (Index = FActive) then
  begin
    if (Index = 1) and FReading then
      ShowEmail(False);
    Exit;
  end;
  if Index < FActive then
    SetNext(Index, TrBack)
  else
    SetNext(Index, TrAdvance);
end;

procedure TD3SwfPda.SelectPda(const Index: Integer);
begin
  if (FGame = nil) or (Index < 0) or (Index >= FGame.Pdas.Count) then
    Exit;
  if Index <> FPda then
  begin
    FPda := Index;
    FEmailFocus := 0;
    FEmailOffset := 0;
    if FPlayingAudio >= 0 then
      FGame.StopPdaSound;
    FPlayingAudio := -1;
  end;
  FDirty := True;
end;

procedure TD3SwfPda.SelectEmail(const Index: Integer);
var
  Names: TStringList;
begin
  Names := EmailNames;
  try
    if (Index < 0) or (Index >= Names.Count) then
      Exit;
  finally
    Names.Free;
  end;
  FEmailFocus := Index;
  ShowEmail(True);
  FDirty := True;
end;

procedure TD3SwfPda.SelectVideo(const Index: Integer);
begin
  ToggleVideo(Index);
end;

procedure TD3SwfPda.SelectAudio(const Index: Integer);
begin
  PlayAudio(Index);
end;

procedure TD3SwfPda.Action(const Code: Integer);
var
  Kind, I: Integer;
begin
  Kind := Code div 100;
  I := Code mod 100;
  case Kind of
    KindNav: SelectScreen(I);
    KindPda: SelectPda(I);
    KindAudio: SelectAudio(I);
    KindInbox: SelectEmail(FEmailOffset + I);
    KindVideo: SelectVideo(FVideoOffset + I);
    KindItem:
      if I <> 0 then
      begin
        if I <= 4 then
          MoveCarousel(1)
        else
          MoveCarousel(-1);
      end;
  end;
end;

procedure TD3SwfPda.Scroll(const Dir: Integer; const Second: Boolean);
var
  Names: TStringList;
  Pda: TD3PdaDecl;
begin
  case FActive of
    0:
      if Second and (FPda > 0) then
      begin
        Pda := PdaDecl(FGame.Pdas[FPda]);
        if (Pda <> nil) and (Pda.Audios.Count > 0) then
          FAudioFocus := (FAudioFocus + Dir + Pda.Audios.Count) mod Pda.Audios.Count;
      end else
      if FGame.Pdas.Count > 0 then
        SelectPda((FPda + Dir + FGame.Pdas.Count) mod FGame.Pdas.Count);
    1:
      if Second or FReading then
      begin
        Names := EmailNames;
        try
          if Names.Count > 0 then
          begin
            FEmailFocus := EnsureRange(FEmailFocus + Dir, 0, Names.Count - 1);
            if FEmailFocus < FEmailOffset then
              FEmailOffset := FEmailFocus;
            if FEmailFocus >= FEmailOffset + InboxSlots then
              FEmailOffset := FEmailFocus - InboxSlots + 1;
          end;
        finally
          Names.Free;
        end;
      end else
      if FGame.Pdas.Count > 0 then
        SelectPda((FPda + Dir + FGame.Pdas.Count) mod FGame.Pdas.Count);
    2:
      if FGame.Videos.Count > 0 then
      begin
        FVideoFocus := EnsureRange(FVideoFocus + Dir, 0, FGame.Videos.Count - 1);
        if FVideoFocus < FVideoOffset then
          FVideoOffset := FVideoFocus;
        if FVideoFocus >= FVideoOffset + VideoSlots then
          FVideoOffset := FVideoFocus - VideoSlots + 1;
        if FActiveVideo >= 0 then
        begin
          FGame.StopPdaSound;
          FActiveVideo := -1;
        end;
      end;
    3: MoveCarousel(Dir);
  end;
  FDirty := True;
end;

procedure TD3SwfPda.PressFocused;
begin
  case FActive of
    0: PlayAudio(FAudioFocus);
    1:
      if not FReading then
        SelectEmail(FEmailFocus);
    2: ToggleVideo(FVideoFocus);
    3: Equip;
  end;
end;

procedure TD3SwfPda.GoBack;
begin
  if (FActive = 1) and FReading then
    ShowEmail(False)
  else
    RequestClose;
end;

procedure TD3SwfPda.Tab(const Dir: Integer);
begin
  { SCROLL_TAB: the next / previous screen, wrapping }
  if FClosing or (FNext <> FActive) or (FActive < 0) then
    Exit;
  if Dir > 0 then
    SetNext((FActive + 1) mod 4, TrAdvance)
  else
    SetNext((FActive + 3) mod 4, TrBack);
end;

function TD3SwfPda.Key(const K: TKey): Boolean;
begin
  Result := True;
  if FClosing then
    Exit;
  case K of
    keyEscape, keyTab, keyBackSpace: GoBack;
    keyArrowUp, keyPageUp: Scroll(-1, K = keyPageUp);
    keyArrowDown, keyPageDown: Scroll(1, K = keyPageDown);
    keyArrowLeft:
      if FActive = 3 then
        Scroll(-1, False)
      else
        Tab(-1);
    keyArrowRight:
      if FActive = 3 then
        Scroll(1, False)
      else
        Tab(1);
    keyQ: Tab(-1);
    keyE: Tab(1);
    keyEnter, keySpace: PressFocused;
    else Result := False;
  end;
end;

procedure TD3SwfPda.Mouse(const X, Y: Single; const Width, Height: Integer; const Down: Boolean);
var
  Hit: TSwfSpriteInstance;
  Code: Integer;
begin
  if FClosing or (FActive < 0) then
    Exit;
  Hit := FMovie.HitTest(X, Y, Width, Height);
  Code := -1;
  if (Hit <> nil) and (Hit.Tag is TTarget) then
    Code := TTarget(Hit.Tag).Code;
  { onRollOver / onRollOut: the over / out frames of list items }
  if Code <> FHover then
  begin
    if (FHover >= 0) and (FHover div 100 <> KindNav) then
      PlayLabel(SpriteForCode(FHover), 'out');
    FHover := Code;
    if (Hit <> nil) and (Code >= 0) and (Code div 100 <> KindNav) then
    begin
      if HasLabel(Hit, 'sel_over') and FItemStates.ContainsKey(Code) and
         ((FItemStates[Code] = 'selecting') or (FItemStates[Code] = 'sel_up')) then
        Hit.PlayFrame('sel_over')
      else
        PlayLabel(Hit, 'over');
    end;
  end;
  { onPress, then onRelease on the same target runs it }
  if Down and (FPress < 0) then
    FPress := Code + 1000000
  else
  if not Down and (FPress >= 0) then
  begin
    if (FPress - 1000000 = Code) and (Code >= 0) then
      Action(Code);
    FPress := -1;
  end;
end;

procedure TD3SwfPda.Update(const Game: TD3Game; const Seconds: Single; const Location: String);
const
  OpenWait = 1.0;
  CloseWait = 1.5;
  MoveWait = 0.6;
begin
  FGame := Game;
  if FLocation <> Location then
  begin
    FLocation := Location;
    FDirty := True;
  end;
  FWait := FWait + Seconds;
  if FClosing then
  begin
    { the movie's closePDA() at the end of its rollOff, or the time }
    FMovie.Update(Seconds);
    if FWait >= CloseWait then
      FClosed := True;
    Exit;
  end;
  { the movie calls activateMenus() as it opens }
  if not FActivated and (FWait >= OpenWait) then
  begin
    FActivated := True;
    SetNext(0, TrForce);
  end;
  if FNext <> FActive then
  begin
    if FActive >= 0 then
      HideScreen(FActive, FTransition);
    if FNext >= 0 then
      ShowScreen(FNext, FTransition);
    FActive := FNext;
    UpdateNav;
  end;
  if FMoveDir <> 0 then
  begin
    FMoveWait := FMoveWait + Seconds;
    if FMoveWait >= MoveWait then
      RefreshCarousel(FMovie, nil);
  end;
  FRefresh := FRefresh + Seconds;
  if FDirty or (FRefresh >= 0.5) or (FActiveVideo >= 0) then
  begin
    FDirty := False;
    FRefresh := 0;
    UpdatePdaList;
    case FActive of
      0: UpdateUserData;
      1: UpdateEmails;
      2: UpdateVideos;
      3: UpdateItems;
    end;
  end;
  FMovie.Update(Seconds);
end;

function TD3SwfPda.Describe: String;
const
  Names: array [-1..3] of String = ('none', 'data', 'emails', 'videos', 'items');
var
  Shown: Integer;
begin
  { the screen a transition goes to, which Update shows next }
  Shown := FActive;
  if FNext >= 0 then
    Shown := FNext;
  Result := Format('screen %s, PDA %d of %d', [Names[EnsureRange(Shown, -1, 3)], FPda,
    FGame.Pdas.Count]);
  case Shown of
    1: Result := Result + Format(', email %d%s', [FEmailFocus, Iff(FReading, ' (reading)', '')]);
    2: Result := Result + Format(', video %d%s', [FVideoFocus, Iff(FActiveVideo >= 0, ' (playing)', '')]);
    3: Result := Result + Format(', weapon %d of %d', [FItemView, Length(FWeapons)]);
  end;
end;

end.
