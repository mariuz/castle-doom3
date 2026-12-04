{
  Copyright 2026 Castle Doom 3 developers.

  This program is free software; you can redistribute it and/or modify it
  under the terms of the GNU General Public License as published by the Free
  Software Foundation; either version 2 of the License, or (at your option)
  any later version.

  Doom 3 BFG's menus: the Flash movies generated/swf/shell.bswf (the title
  menu) and pause.bswf (the menu over a paused game), driven like
  idMenuHandler_Shell and its screens in the Doom 3 BFG source
  (neo/d3xp/menus: MenuHandler_Shell, MenuScreen_Shell_Root, _Pause,
  _Singleplayer, _NewGame, _Difficulty, _Load, _Save, _Settings, and the
  widgets MenuWidget_DynamicList, _Button, _MenuBar, _Help). A screen comes
  with its rollOn frames and goes with its rollOff ones, its options list
  is "info/options/item<n>" (label0's text, the selecting / unselecting /
  over / out frames), the help tooltip shows the focused option's
  description, the small and large frames and the logo follow the screen
  like UpdateBGState. On PC the title's root screen is the "pcBar" menu bar
  (Campaign, Multiplayer, Settings, Credits, Quit).

  What the menu asks of the game goes to OnCommand: "resume", "newgame
  <map> <skill>", "loadgame <save>", "savegame <save>" (an empty name: a
  new save), "exit" (the title menu), "quit", "settings <page>",
  "credits", "multiplayer".
}
unit Doom3SwfMenu;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleKeysMouse,
  Doom3Swf;

type
  TSwfMenuCommandEvent = procedure(const Command: String) of object;

  TD3SwfMenu = class
  strict private
    type
      { what a mouse target sprite does (its Tag) }
      TTarget = class
        Code: Integer;
      end;
      TOption = record
        Text, Desc, Action: String;
        Disabled: Boolean;
      end;
    const
      ScRoot = 0;
      ScCampaign = 1;
      ScNewGame = 2;
      ScDifficulty = 3;
      ScLoad = 4;
      ScSave = 5;
      ScSettings = 6;
      ScreenCount = 7;
      TrSimple = 0;
      TrAdvance = 1;
      TrBack = 2;
      { mouse target codes: kind * 100 + index }
      KindOption = 1;
      KindBar = 2;
      KindBack = 3;
      BarSlots = 6;
    var
      FMovie: TD3Swf;
      FInGame, FDead: Boolean;
      FTargets: specialize TObjectDictionary<Integer, TTarget>;
      FItemStates: specialize TDictionary<Integer, String>;
      FActive, FNext, FTransition: Integer;
      FOptions: array of TOption;
      FBar: array of TOption;
      FFocus, FOffset, FBarFocus: Integer;
      FHover, FPress: Integer;
      FSmallFrame, FLargeFrame, FBgShowing: Boolean;
      FClosing, FClosed: Boolean;
      FCloseWait: Single;
      FDirty: Boolean;
      FGameType: Integer;
      FSaveNames, FSaveTitles, FSaveInfos: TStringList;
      FOnCommand: TSwfMenuCommandEvent;
      FHelpText: String;
    procedure Ignore(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure CloseMenu(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure GetPlatform(const Movie: TD3Swf; const Args: TSwfValueArray);
    function Target(const Code: Integer): TTarget;
    procedure Bind(const Sp: TSwfSpriteInstance; const Code: Integer);
    function Sprite(const Path: array of String): TSwfSpriteInstance;
    function ScreenSprite(const Index: Integer): TSwfSpriteInstance;
    function ScreenName(const Index: Integer): String;
    procedure SetTxt(const Sp: TSwfSpriteInstance; const Path: array of String; const S: String);
    function HasLabel(const Sp: TSwfSpriteInstance; const LabelName: String): Boolean;
    procedure PlayLabel(const Sp: TSwfSpriteInstance; const LabelName: String);
    procedure ItemState(const Sp: TSwfSpriteInstance; const Code: Integer; const Focused, Disabled: Boolean);
    function SlotCount(const Index: Integer): Integer;
    procedure AddOption(const Text, Desc, Action: String; const Disabled: Boolean = False);
    procedure BuildOptions(const Index: Integer);
    procedure BuildBar;
    procedure ShowScreen(const Index, Transition: Integer);
    procedure HideScreen(const Index, Transition: Integer);
    procedure UpdateBgState(const Next: Integer);
    procedure UpdateScreen;
    procedure UpdateBar;
    procedure UpdateHelp;
    procedure Command(const Cmd: String);
    procedure RunAction(const Action: String);
    procedure Back;
    procedure MoveFocus(const Dir: Integer);
    procedure PressFocused;
    procedure Action(const Code: Integer);
  public
    constructor Create;
    destructor Destroy; override;
    { pause.bswf (InGame) or shell.bswf; False when the data hasn't it }
    function Load(const InGame: Boolean): Boolean;
    { the movie from its start, then the root screen; Dead: the player is
      dead (the pause menu has no Return to Game and Save Game then) }
    procedure Open(const Dead: Boolean = False);
    { the in-game menu rolls off, then Closed }
    procedure RequestClose;
    procedure Update(const Seconds: Single);
    { the mouse at X, Y (pixels from the top left of a Width x Height
      screen); Down: the left button }
    procedure Mouse(const X, Y: Single; const Width, Height: Integer; const Down: Boolean);
    { a key pressed; False when the menu doesn't use it }
    function Key(const K: TKey): Boolean;
    { the saved games, newest first: the names, the titles shown, the
      details (the date and the map) }
    procedure SetSaves(const Names, Titles, Infos: TStrings);
    { a screen by its name (root, campaign, newgame, difficulty, load, save,
      settings), an option of the shown screen, the bar's (title root) }
    function SelectScreen(const AName: String): Boolean;
    procedure SelectOption(const Index: Integer);
    procedure FocusOption(const Index: Integer);
    property Movie: TD3Swf read FMovie;
    property InGame: Boolean read FInGame;
    property Closed: Boolean read FClosed;
    property OnCommand: TSwfMenuCommandEvent read FOnCommand write FOnCommand;
    { the log line of what is shown }
    function Describe: String;
  end;

{ The start map and the skill of BFG's new game types (MenuHandler_Shell's
  StartGame): 0 Doom 3, 1 Resurrection of Evil, 2 the Lost Mission }
function SwfMenuNewGameMap(const GameType: Integer): String;

implementation

uses
  Math, CastleLog, CastleUtils,
  Doom3Decls;

function SwfMenuNewGameMap(const GameType: Integer): String;
begin
  case GameType of
    1: Result := 'game/erebus1';
    2: Result := 'game/le_enpro1';
    else Result := 'game/mars_city1';
  end;
end;

{ Doom 3's color escapes left out, like idSWF's text }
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

constructor TD3SwfMenu.Create;
begin
  inherited Create;
  FMovie := TD3Swf.Create;
  FTargets := specialize TObjectDictionary<Integer, TTarget>.Create([doOwnsValues]);
  FItemStates := specialize TDictionary<Integer, String>.Create;
  FSaveNames := TStringList.Create;
  FSaveTitles := TStringList.Create;
  FSaveInfos := TStringList.Create;
  FActive := -1;
  FNext := -1;
  FHover := -1;
  FPress := -1;
end;

destructor TD3SwfMenu.Destroy;
begin
  FreeAndNil(FMovie);
  FreeAndNil(FTargets);
  FreeAndNil(FItemStates);
  FreeAndNil(FSaveNames);
  FreeAndNil(FSaveTitles);
  FreeAndNil(FSaveInfos);
  inherited;
end;

function TD3SwfMenu.Load(const InGame: Boolean): Boolean;
const
  Natives: array [0..7] of String = ('inhibitControl', 'useInhibit', 'playSound', 'stopSounds',
    'precacheSound', 'refreshCarousel', 'updateCredits', 'updateMenuDisplay');
var
  N: String;
begin
  FInGame := InGame;
  { the natives before the load: the first frame's actions call them }
  for N in Natives do
    FMovie.SetNative(N, @Ignore);
  FMovie.SetNative('closeMenu', @CloseMenu);
  FMovie.SetNative('getPlatform', @GetPlatform);
  FMovie.SetNative('getTruePlatform', @GetPlatform);
  if InGame then
    Result := FMovie.Load('generated/swf/pause.bswf')
  else
    Result := FMovie.Load('generated/swf/shell.bswf');
end;

procedure TD3SwfMenu.Ignore(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
end;

procedure TD3SwfMenu.CloseMenu(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  { the pause movie's roll off ends with closeMenu() }
  if FClosing then
    FClosed := True;
end;

procedure TD3SwfMenu.GetPlatform(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  { idSWF's built-in: PC (2) }
  Movie.NativeResult := SwfValNum(2);
end;

function TD3SwfMenu.Target(const Code: Integer): TTarget;
begin
  if not FTargets.TryGetValue(Code, Result) then
  begin
    Result := TTarget.Create;
    Result.Code := Code;
    FTargets.Add(Code, Result);
  end;
end;

procedure TD3SwfMenu.Bind(const Sp: TSwfSpriteInstance; const Code: Integer);
begin
  if Sp = nil then
    Exit;
  Sp.MouseTarget := True;
  Sp.Tag := Target(Code);
end;

function TD3SwfMenu.Sprite(const Path: array of String): TSwfSpriteInstance;
begin
  Result := FMovie.Nested(Path);
end;

function TD3SwfMenu.ScreenName(const Index: Integer): String;
begin
  case Index of
    ScRoot: Result := Iff(FInGame, 'menuPause', 'menuMain');
    ScCampaign: Result := 'menuCampaign';
    ScNewGame: Result := 'menuNewGame';
    ScDifficulty: Result := 'menuDifficulty';
    ScLoad: Result := 'menuLoad';
    ScSave: Result := 'menuSave';
    ScSettings: Result := 'menuSettings';
    else Result := '';
  end;
end;

function TD3SwfMenu.ScreenSprite(const Index: Integer): TSwfSpriteInstance;
begin
  if ScreenName(Index) = '' then
    Exit(nil);
  Result := Sprite([ScreenName(Index)]);
end;

procedure TD3SwfMenu.SetTxt(const Sp: TSwfSpriteInstance; const Path: array of String; const S: String);
var
  T: TSwfTextInstance;
  Shown: String;
begin
  if Sp = nil then
    Exit;
  T := Sp.NestedText(Path);
  if T = nil then
    Exit;
  Shown := D3LangString(S);
  if Pos('^', Shown) > 0 then
    Shown := StripColors(Shown);
  if T.Text <> Shown then
    T.SetText(Shown);
end;

function TD3SwfMenu.HasLabel(const Sp: TSwfSpriteInstance; const LabelName: String): Boolean;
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

procedure TD3SwfMenu.PlayLabel(const Sp: TSwfSpriteInstance; const LabelName: String);
begin
  if HasLabel(Sp, LabelName) then
    Sp.PlayFrame(LabelName);
end;

procedure TD3SwfMenu.ItemState(const Sp: TSwfSpriteInstance; const Code: Integer;
  const Focused, Disabled: Boolean);
var
  Old, New_: String;
begin
  { idMenuWidget_Button::AnimateToState: selecting when the focus comes,
    unselecting when it goes, disabled }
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

function TD3SwfMenu.SlotCount(const Index: Integer): Integer;
begin
  { NUM_<screen>_OPTIONS }
  case Index of
    ScRoot: Result := 6;
    ScLoad, ScSave: Result := 10;
    else Result := 8;
  end;
end;

procedure TD3SwfMenu.AddOption(const Text, Desc, Action: String; const Disabled: Boolean);
begin
  SetLength(FOptions, Length(FOptions) + 1);
  FOptions[High(FOptions)].Text := Text;
  FOptions[High(FOptions)].Desc := Desc;
  FOptions[High(FOptions)].Action := Action;
  FOptions[High(FOptions)].Disabled := Disabled;
end;

procedure TD3SwfMenu.BuildOptions(const Index: Integer);
var
  I: Integer;
begin
  FOptions := nil;
  case Index of
    ScRoot:
      if FInGame then
      begin
        { idMenuScreen_Shell_Pause::ShowScreen (single player) }
        if FDead then
        begin
          AddOption('#str_02187', '#str_02213', 'screen load');
          AddOption('#str_swf_settings', '#str_02206', 'screen settings');
          AddOption('#str_swf_exit_game', '#str_swf_exit_game_desc', 'cmd exit');
        end else
        begin
          AddOption('#str_04106', '#str_swf_resume_desc', 'cmd resume');
          AddOption('#str_02179', '#str_02211', 'screen save');
          AddOption('#str_02187', '#str_02213', 'screen load');
          AddOption('#str_swf_settings', '#str_02206', 'screen settings');
          AddOption('#str_swf_exit_game', '#str_swf_exit_game_desc', 'cmd exit');
        end;
      end;
      { the title's root on PC: no options, the menu bar instead }
    ScCampaign:
      begin
        { idMenuScreen_Shell_Singleplayer: Continue when there are saves }
        if FSaveNames.Count > 0 then
          AddOption('#str_swf_continue_game', '#str_swf_continue_desc', 'load 0');
        AddOption('#str_01866', '#str_02209', 'screen newgame');
        AddOption('#str_01867', '#str_02213', 'screen load');
      end;
    ScNewGame:
      begin
        AddOption('#str_swf_doom3', '', 'gametype 0');
        AddOption('#str_swf_resurrection', '', 'gametype 1');
        AddOption('#str_swf_lost_episodes', '', 'gametype 2');
      end;
    ScDifficulty:
      begin
        AddOption('#str_04089', '#str_02358', 'skill 0');
        AddOption('#str_04091', '#str_02360', 'skill 1');
        AddOption('#str_04093', '#str_02362', 'skill 2');
        { locked until the game is finished on another difficulty }
        AddOption('#str_02357', '#str_02364', 'skill 3', True);
      end;
    ScLoad:
      if FSaveNames.Count = 0 then
        AddOption('#str_no_saves_found', '', '', True)
      else
        for I := 0 to FSaveNames.Count - 1 do
          AddOption(FSaveTitles[I], '', 'load ' + IntToStr(I));
    ScSave:
      begin
        AddOption('#str_swf_new_save_game', '', 'save -1');
        for I := 0 to FSaveNames.Count - 1 do
          if not SameText(FSaveNames[I], 'autosave') then
            AddOption(FSaveTitles[I], '', 'save ' + IntToStr(I));
      end;
    ScSettings:
      begin
        AddOption('#str_04158', '#str_02166', 'cmd settings controls');
        AddOption('#str_02401', '#str_02168', 'cmd settings game');
        AddOption('#str_04160', '#str_02170', 'cmd settings system');
      end;
  end;
end;

procedure TD3SwfMenu.BuildBar;
begin
  { idMenuHandler_Shell::SetupPCOptions (retail) }
  FBar := nil;
  if FInGame then
    Exit;
  SetLength(FBar, 5);
  FBar[0].Text := '#str_swf_campaign';
  FBar[0].Desc := '#str_swf_campaign_desc';
  FBar[0].Action := 'screen campaign';
  FBar[1].Text := '#str_swf_multiplayer';
  FBar[1].Desc := '#str_02215';
  FBar[1].Action := 'cmd multiplayer';
  FBar[2].Text := '#str_swf_settings';
  FBar[2].Desc := '#str_02206';
  FBar[2].Action := 'screen settings';
  FBar[3].Text := '#str_swf_credits';
  FBar[3].Desc := '#str_02219';
  FBar[3].Action := 'cmd credits';
  FBar[4].Text := '#str_swf_quit';
  FBar[4].Desc := '#str_01976';
  FBar[4].Action := 'cmd quit';
end;

procedure TD3SwfMenu.Open(const Dead: Boolean);
const
  Prompts: array [0..5] of String = ('joy1', 'joy2', 'joy3', 'joy4', 'joy10', 'tab');
var
  N: String;
  Sp: TSwfSpriteInstance;
begin
  FDead := Dead;
  { idSWF::Activate: the movie from its start }
  FMovie.Restart;
  FItemStates.Clear;
  FActive := -1;
  FNext := ScRoot;
  FTransition := TrSimple;
  FFocus := 0;
  FOffset := 0;
  FBarFocus := 0;
  FHover := -1;
  FPress := -1;
  FClosing := False;
  FClosed := False;
  FSmallFrame := False;
  FLargeFrame := False;
  FBgShowing := True;
  FDirty := True;
  FHelpText := '';
  { the command bar's prompts: empty on PC (the keys work without them) }
  for N in Prompts do
  begin
    Sp := Sprite(['prompts', N]);
    if Sp <> nil then
      Sp.SetVisible(False);
  end;
  BuildBar;
  Sp := Sprite(['pcBar']);
  if Sp <> nil then
    Sp.SetVisible(not FInGame);
end;

procedure TD3SwfMenu.RequestClose;
begin
  if FClosing then
    Exit;
  { idMenuHandler_Shell::Update with SHELL_AREA_INVALID }
  FClosing := True;
  FCloseWait := 0;
  if FActive >= 0 then
    HideScreen(FActive, TrSimple);
  PlayLabel(Sprite(['pause_bg']), 'rollOff');
  PlayLabel(Sprite(['_fullscreen']), 'rollOff');
  if FSmallFrame then
    PlayLabel(Sprite(['smallFrame']), 'rollOff');
  if FLargeFrame then
    PlayLabel(Sprite(['smallFrameMP']), 'rollOff');
  FActive := -1;
  FNext := -1;
end;

procedure TD3SwfMenu.SetSaves(const Names, Titles, Infos: TStrings);
begin
  FSaveNames.Assign(Names);
  FSaveTitles.Assign(Titles);
  FSaveInfos.Assign(Infos);
  while FSaveTitles.Count < FSaveNames.Count do
    FSaveTitles.Add(FSaveNames[FSaveTitles.Count]);
  while FSaveInfos.Count < FSaveNames.Count do
    FSaveInfos.Add('');
  FDirty := True;
end;

procedure TD3SwfMenu.UpdateBgState(const Next: Integer);

  procedure Frame(const AName: String; const Show: Boolean; var Showing: Boolean);
  begin
    if Show = Showing then
      Exit;
    PlayLabel(Sprite([AName]), Iff(Show, 'rollOn', 'rollOff'));
    Showing := Show;
  end;

var
  Logo: Boolean;
begin
  { idMenuHandler_Shell::UpdateBGState: the small frame behind the short
    lists, the large one behind the saves; the logo when neither }
  Frame('smallFrame', Next in [ScCampaign, ScNewGame, ScDifficulty, ScSettings], FSmallFrame);
  Frame('smallFrameMP', Next in [ScLoad, ScSave], FLargeFrame);
  if FInGame then
    Exit;
  Logo := not (FSmallFrame or FLargeFrame);
  if Logo <> FBgShowing then
  begin
    PlayLabel(Sprite(['logoInfo']), Iff(Logo, 'rollOn', 'rollOff'));
    PlayLabel(Sprite(['background']), Iff(Logo, 'rollOff', 'rollOn'));
    FBgShowing := Logo;
  end;
end;

procedure TD3SwfMenu.ShowScreen(const Index, Transition: Integer);
var
  Sp: TSwfSpriteInstance;
begin
  { idMenuScreen::ShowScreen }
  BuildOptions(Index);
  FFocus := 0;
  FOffset := 0;
  if Index = ScDifficulty then
    FFocus := 1;
  FItemStates.Clear;
  FHelpText := '';
  Sp := ScreenSprite(Index);
  if Sp = nil then
    Exit;
  Sp.SetVisible(True);
  case Transition of
    TrSimple: PlayLabel(Sp, 'rollOn');
    TrAdvance: PlayLabel(Sp, 'rollOnFront');
    else PlayLabel(Sp, 'rollOnBack');
  end;
  FDirty := True;
end;

procedure TD3SwfMenu.HideScreen(const Index, Transition: Integer);
var
  Sp: TSwfSpriteInstance;
begin
  Sp := ScreenSprite(Index);
  if Sp = nil then
    Exit;
  case Transition of
    TrSimple: PlayLabel(Sp, 'rollOff');
    TrAdvance: PlayLabel(Sp, 'rollOffBack');
    else PlayLabel(Sp, 'rollOffFront');
  end;
end;

procedure TD3SwfMenu.UpdateScreen;
const
  Headings: array [0..ScreenCount - 1] of String = ('', '#str_swf_campaign', '#str_02207',
    '#str_04088', '#str_02187', '#str_02179', '#str_swf_settings');
var
  Scr, Options, Item, Sp: TSwfSpriteInstance;
  I, N, Code: Integer;
  BackLabel, Info: String;
begin
  Scr := ScreenSprite(FActive);
  if Scr = nil then
    Exit;
  if Headings[FActive] <> '' then
    SetTxt(Scr, ['info', 'txtHeading'], Headings[FActive]);
  { idMenuWidget_DynamicList::Update }
  Options := Scr.Nested(['info', 'options']);
  if Options <> nil then
    for I := 0 to SlotCount(FActive) - 1 do
    begin
      Item := Options.Nested(['item' + IntToStr(I)]);
      if Item = nil then
        Continue;
      N := FOffset + I;
      Code := KindOption * 100 + I;
      if N >= Length(FOptions) then
      begin
        Item.SetVisible(False);
        FItemStates.Remove(Code);
        Continue;
      end;
      Item.SetVisible(True);
      Bind(Item, Code);
      { the state's frames place the label again: its text after them }
      ItemState(Item, Code, N = FFocus, FOptions[N].Disabled);
      SetTxt(Item, ['label0', 'txtVal'], FOptions[N].Text);
    end;
  Sp := Options;
  if Sp <> nil then
  begin
    if Sp.Nested(['upIndicator']) <> nil then
      Sp.Nested(['upIndicator']).SetVisible(FOffset > 0);
    if Sp.Nested(['downIndicator']) <> nil then
      Sp.Nested(['downIndicator']).SetVisible(FOffset + SlotCount(FActive) < Length(FOptions));
  end;
  { the back button: where it goes }
  case FActive of
    ScCampaign: BackLabel := '#str_02305';
    ScNewGame: BackLabel := '#str_swf_campaign';
    ScDifficulty: BackLabel := '#str_02207';
    ScLoad: BackLabel := Iff(FInGame, '#str_swf_pause_menu', '#str_swf_campaign');
    ScSave: BackLabel := '#str_swf_pause_menu';
    ScSettings: BackLabel := Iff(FInGame, '#str_swf_pause_menu', '#str_02305');
    else BackLabel := '';
  end;
  Item := Scr.Nested(['info', 'btnBack']);
  if Item <> nil then
  begin
    Item.SetVisible(BackLabel <> '');
    if BackLabel <> '' then
    begin
      Bind(Item, KindBack * 100);
      SetTxt(Item, ['label0', 'txtVal'], BackLabel);
    end;
  end;
  Item := Scr.Nested(['info', 'btnDelete']);
  if Item <> nil then
    Item.SetVisible(False);
  { idMenuWidget_Shell_SaveInfo: the focused save's details }
  if FActive in [ScLoad, ScSave] then
  begin
    Info := '';
    N := -1;
    if (FFocus >= 0) and (FFocus < Length(FOptions)) then
    begin
      if Copy(FOptions[FFocus].Action, 1, 5) = 'load ' then
        N := StrToIntDef(Copy(FOptions[FFocus].Action, 6, MaxInt), -1)
      else
      if Copy(FOptions[FFocus].Action, 1, 5) = 'save ' then
        N := StrToIntDef(Copy(FOptions[FFocus].Action, 6, MaxInt), -1);
    end;
    if (N >= 0) and (N < FSaveInfos.Count) then
      Info := FSaveInfos[N];
    Sp := Scr.Nested(['info', 'details']);
    if Sp <> nil then
    begin
      Sp.SetVisible(True);
      SetTxt(Sp, ['txtDesc'], Info);
    end;
  end;
  UpdateHelp;
end;

procedure TD3SwfMenu.UpdateBar;
var
  Bar, Btn, Backing: TSwfSpriteInstance;
  I, Code: Integer;
  T: TSwfTextInstance;
  Pos, Total: Single;
begin
  { idMenuWidget_MenuBar::Update: the buttons side by side, 45 apart,
    the bar centered; idMenuWidget_MenuButton::Update }
  Bar := Sprite(['pcBar']);
  if (Bar = nil) or FInGame then
    Exit;
  Pos := 0;
  Total := 0;
  for I := 0 to BarSlots - 1 do
  begin
    Btn := Bar.Nested(['btn' + IntToStr(I)]);
    if Btn = nil then
      Continue;
    if I >= Length(FBar) then
    begin
      Btn.SetVisible(False);
      Continue;
    end;
    if I <> 0 then
      Total := Total + 45;
    Btn.SetVisible(True);
    Code := KindBar * 100 + I;
    Bind(Btn, Code);
    ItemState(Btn, Code, (FActive = ScRoot) and (I = FBarFocus), False);
    T := Btn.NestedText(['txtVal']);
    if T <> nil then
    begin
      if T.Text <> D3LangString(FBar[I].Text) then
        T.SetText(D3LangString(FBar[I].Text));
      T.SetStrokeInfo(True, 0.7, 1.25);
      Btn.SetXPos(Pos);
      Total := Total + T.TextLength;
      Pos := Pos + 45 + T.TextLength;
      if Btn.Nested(['sel', 'bar']) <> nil then
      begin
        Btn.Nested(['sel', 'bar']).SetXPos(T.TextLength / 2);
        Btn.Nested(['sel', 'bar']).SetXScale(T.TextLength / 300);
      end;
      if Btn.Nested(['hover', 'bar']) <> nil then
      begin
        Btn.Nested(['hover', 'bar']).SetXPos(T.TextLength / 2);
        Btn.Nested(['hover', 'bar']).SetXScale(T.TextLength / 352);
      end;
      if Btn.Nested(['hitBox']) <> nil then
        Btn.Nested(['hitBox']).SetXScale(T.TextLength / 235);
    end;
  end;
  Bar.SetXPos(640 - Total / 2);
  Backing := Bar.Nested(['backing']);
  if Backing <> nil then
  begin
    Backing.SetVisible(True);
    Backing.SetXPos(Total / 2);
  end;
end;

procedure TD3SwfMenu.UpdateHelp;
var
  Help: TSwfSpriteInstance;
  Msg: String;
begin
  { idMenuWidget_Help::Update: the focused (or hovered) option's
    description, shown with its show frames, hidden with hide }
  Help := Sprite([ScreenName(FActive), 'info', 'helpTooltip']);
  if Help = nil then
    Exit;
  Msg := '';
  if (FActive = ScRoot) and not FInGame then
  begin
    if (FBarFocus >= 0) and (FBarFocus < Length(FBar)) then
      Msg := FBar[FBarFocus].Desc;
  end else
  if (FFocus >= 0) and (FFocus < Length(FOptions)) then
    Msg := FOptions[FFocus].Desc;
  if Msg <> FHelpText then
  begin
    FHelpText := Msg;
    if Msg <> '' then
      PlayLabel(Help, 'show')
    else
      PlayLabel(Help, 'hide');
  end;
  if Msg <> '' then
    SetTxt(Help, ['txtOption', 'txtValue'], Msg);
end;

procedure TD3SwfMenu.Command(const Cmd: String);
begin
  WritelnLog('Doom3SwfMenu', 'Flash menu command "%s"', [Cmd]);
  if Assigned(FOnCommand) then
    FOnCommand(Cmd);
end;

function ScreenIndex(const AName: String): Integer;
const
  Names: array [0..6] of String = ('root', 'campaign', 'newgame', 'difficulty', 'load', 'save', 'settings');
var
  I: Integer;
begin
  for I := 0 to High(Names) do
    if SameText(Names[I], AName) then
      Exit(I);
  Result := -1;
end;

procedure TD3SwfMenu.RunAction(const Action: String);
var
  Verb, Arg: String;
  P, N: Integer;
begin
  P := Pos(' ', Action);
  if P = 0 then
  begin
    Verb := Action;
    Arg := '';
  end else
  begin
    Verb := Copy(Action, 1, P - 1);
    Arg := Copy(Action, P + 1, MaxInt);
  end;
  case Verb of
    'screen': SelectScreen(Arg);
    'cmd': Command(Arg);
    'gametype':
      begin
        FGameType := StrToIntDef(Arg, 0);
        SelectScreen('difficulty');
      end;
    'skill': Command(Format('newgame %s %s', [SwfMenuNewGameMap(FGameType), Arg]));
    'load':
      begin
        N := StrToIntDef(Arg, -1);
        if (N >= 0) and (N < FSaveNames.Count) then
          Command('loadgame ' + FSaveNames[N]);
      end;
    'save':
      begin
        N := StrToIntDef(Arg, -1);
        if (N >= 0) and (N < FSaveNames.Count) then
          Command('savegame ' + FSaveNames[N])
        else
          Command('savegame');
      end;
  end;
end;

function TD3SwfMenu.SelectScreen(const AName: String): Boolean;
var
  I: Integer;
begin
  I := ScreenIndex(AName);
  Result := (I >= 0) and (ScreenSprite(I) <> nil);
  if not Result or FClosing then
    Exit;
  if I = FNext then
    Exit;
  FNext := I;
  FTransition := TrSimple;
end;

procedure TD3SwfMenu.Back;
begin
  { WIDGET_ACTION_GO_BACK of each screen }
  case FActive of
    ScRoot:
      if FInGame and not FDead then
        Command('resume');
    ScCampaign, ScSettings: SelectScreen('root');
    ScNewGame: SelectScreen('campaign');
    ScDifficulty: SelectScreen('newgame');
    ScLoad: SelectScreen(Iff(FInGame, 'root', 'campaign'));
    ScSave: SelectScreen('root');
  end;
end;

procedure TD3SwfMenu.FocusOption(const Index: Integer);
begin
  if (FActive = ScRoot) and not FInGame then
  begin
    if (Index >= 0) and (Index < Length(FBar)) then
      FBarFocus := Index;
  end else
  if (Index >= 0) and (Index < Length(FOptions)) then
  begin
    FFocus := Index;
    if FFocus < FOffset then
      FOffset := FFocus;
    if FFocus >= FOffset + SlotCount(FActive) then
      FOffset := FFocus - SlotCount(FActive) + 1;
  end;
  FDirty := True;
end;

procedure TD3SwfMenu.MoveFocus(const Dir: Integer);
var
  N, I: Integer;
begin
  if (FActive = ScRoot) and not FInGame then
  begin
    if Length(FBar) > 0 then
      FocusOption((FBarFocus + Dir + Length(FBar)) mod Length(FBar));
    Exit;
  end;
  N := Length(FOptions);
  if N = 0 then
    Exit;
  { wrapping, past the disabled ones }
  I := FFocus;
  repeat
    I := (I + Dir + N) mod N;
  until (not FOptions[I].Disabled) or (I = FFocus);
  FocusOption(I);
end;

procedure TD3SwfMenu.SelectOption(const Index: Integer);
begin
  if (FActive = ScRoot) and not FInGame then
  begin
    if (Index < 0) or (Index >= Length(FBar)) then
      Exit;
    FBarFocus := Index;
    FDirty := True;
    RunAction(FBar[Index].Action);
    Exit;
  end;
  if (Index < 0) or (Index >= Length(FOptions)) or FOptions[Index].Disabled then
    Exit;
  FocusOption(Index);
  RunAction(FOptions[Index].Action);
end;

procedure TD3SwfMenu.PressFocused;
begin
  if (FActive = ScRoot) and not FInGame then
    SelectOption(FBarFocus)
  else
    SelectOption(FFocus);
end;

procedure TD3SwfMenu.Action(const Code: Integer);
begin
  case Code div 100 of
    KindOption: SelectOption(FOffset + Code mod 100);
    KindBar: SelectOption(Code mod 100);
    KindBack: Back;
  end;
end;

function TD3SwfMenu.Key(const K: TKey): Boolean;
begin
  Result := True;
  if FClosing or (FActive < 0) or (FNext <> FActive) then
    Exit;
  case K of
    keyEscape, keyBackSpace: Back;
    keyArrowUp: MoveFocus(-1);
    keyArrowDown: MoveFocus(1);
    keyArrowLeft:
      if (FActive = ScRoot) and not FInGame then
        MoveFocus(-1);
    keyArrowRight:
      if (FActive = ScRoot) and not FInGame then
        MoveFocus(1);
    keyEnter, keySpace: PressFocused;
    else Result := False;
  end;
end;

procedure TD3SwfMenu.Mouse(const X, Y: Single; const Width, Height: Integer; const Down: Boolean);
var
  Hit, Old: TSwfSpriteInstance;
  Code: Integer;
begin
  if FClosing or (FActive < 0) then
    Exit;
  Hit := FMovie.HitTest(X, Y, Width, Height);
  Code := -1;
  if (Hit <> nil) and (Hit.Tag is TTarget) then
    Code := TTarget(Hit.Tag).Code;
  { onRollOver / onRollOut: the over / out frames; the focus follows the
    mouse like the list's focus on PC }
  if Code <> FHover then
  begin
    if FHover >= 0 then
    begin
      case FHover div 100 of
        KindOption: Old := Sprite([ScreenName(FActive), 'info', 'options', 'item' + IntToStr(FHover mod 100)]);
        KindBar: Old := Sprite(['pcBar', 'btn' + IntToStr(FHover mod 100)]);
        KindBack: Old := Sprite([ScreenName(FActive), 'info', 'btnBack']);
        else Old := nil;
      end;
      PlayLabel(Old, 'out');
    end;
    FHover := Code;
    if (Hit <> nil) and (Code >= 0) then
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

procedure TD3SwfMenu.Update(const Seconds: Single);
const
  CloseWait = 0.6;
begin
  if FClosing then
  begin
    FMovie.Update(Seconds);
    FCloseWait := FCloseWait + Seconds;
    if FCloseWait >= CloseWait then
      FClosed := True;
    Exit;
  end;
  if FNext <> FActive then
  begin
    UpdateBgState(FNext);
    if FActive >= 0 then
      HideScreen(FActive, FTransition);
    if FNext >= 0 then
      ShowScreen(FNext, FTransition);
    FActive := FNext;
    FHover := -1;
  end;
  { every frame: the items' frames place their labels again (with the
    movie's placeholder text), the texts are set again when they differ }
  FDirty := False;
  FMovie.Update(Seconds);
  UpdateScreen;
  UpdateBar;
end;

function TD3SwfMenu.Describe: String;
const
  Names: array [-1..ScreenCount - 1] of String = ('none', 'root', 'campaign', 'newgame',
    'difficulty', 'load', 'save', 'settings');
var
  Shown: Integer;
begin
  Shown := FActive;
  if FNext >= 0 then
    Shown := FNext;
  Result := Format('%s, screen %s', [Iff(FInGame, 'pause', 'shell'), Names[EnsureRange(Shown, -1, ScreenCount - 1)]]);
  if Shown = FActive then
  begin
    if (FActive = ScRoot) and not FInGame then
    begin
      if (FBarFocus >= 0) and (FBarFocus < Length(FBar)) then
        Result := Result + Format(', bar focus %d (%s)', [FBarFocus, D3LangString(FBar[FBarFocus].Text)]);
    end else
    if (FFocus >= 0) and (FFocus < Length(FOptions)) then
      Result := Result + Format(', %d options, focus %d (%s)', [Length(FOptions), FFocus,
        StripColors(D3LangString(FOptions[FFocus].Text))]);
  end;
end;

end.
