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

  The settings pages (MenuScreen_Shell_Controls, _GameOptions,
  _SystemOptions, _Bindings, MenuWidget_ControlButton): an option's "type"
  sprite shows its kind (a button, a slider bar, a value, a switch), the
  value is in "sliderText" or the bar's frame, btnLess / btnMore and the
  left / right keys change it. They edit this port's settings (GuiCvars
  through SetGuiCvar, the key bindings of Doom3Settings). The credits
  (MenuScreen_Shell_Credits) roll 16 lines at a time: the movie calls
  updateCredits when a roll ends. Doom 3 BFG's own list of names is in its
  source code, not its data: this port's credits roll instead.

  What the menu asks of the game goes to OnCommand: "resume", "newgame
  <map> <skill>", "loadgame <save>", "savegame <save>" (an empty name: a
  new save), "exit" (the title menu), "quit", "binds" (the key bindings
  changed), "multiplayer".
}
unit Doom3SwfMenu;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Generics.Collections,
  CastleKeysMouse,
  Doom3Swf, Doom3SwfDialog;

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
        { idMenuWidget_ControlButton's optionType (OkButton...) and the
          setting it shows (ControlValue) }
        Kind: Integer;
        Setting: String;
        { the bindings: a heading row (no command), the keys }
        Heading: Boolean;
        Keys: String;
      end;
    const
      ScRoot = 0;
      ScCampaign = 1;
      ScNewGame = 2;
      ScDifficulty = 3;
      ScLoad = 4;
      ScSave = 5;
      ScSettings = 6;
      ScControls = 7;
      ScGameOptions = 8;
      ScSystem = 9;
      ScBindings = 10;
      ScCredits = 11;
      ScreenCount = 12;
      { OPTION_BUTTON_TEXT, OPTION_SLIDER_BAR, _TEXT, _TOGGLE }
      OkButton = 0;
      OkBar = 1;
      OkText = 2;
      OkToggle = 3;
      TrSimple = 0;
      TrAdvance = 1;
      TrBack = 2;
      { mouse target codes: kind * 100 + index }
      KindOption = 1;
      KindBar = 2;
      KindBack = 3;
      KindLess = 4;
      KindMore = 5;
      KindRestore = 6;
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
      FBindWait, FIgnoreUntilUp: Boolean;
      FBindCommand: String;
      FCreditIndex: Integer;
      FDefaultFov: Integer;
      { BFG's dialog.bswf over the menu (nil without it: no questions) }
      FDialog: TD3SwfDialog;
      { the anti-aliasing when the system page showed (a restart applies
        it) }
      FShownAntialiasing: String;
    { idCommonDialog::AddDialog: a question; without the dialog movie the
      first option's action runs at once }
    procedure Ask(const Title, Message: String; const Texts, Actions: array of String;
      const Cancel: Integer);
    procedure DialogAction(const Action: String);
    procedure Ignore(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure CloseMenu(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure UpdateCreditsNative(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure UpdateCredits;
    procedure UpdateBindings;
    { the setting's value shown (a text or a switch), the bar's 0..100 }
    function ControlValue(const Setting: String): String;
    function ControlPercent(const Setting: String): Single;
    { the focused / an option's setting one step (Dir -1 or 1) }
    procedure Adjust(const Index, Dir: Integer);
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
    { the bindings page waits for a key (BindKey) }
    property BindWaiting: Boolean read FBindWait;
    { Doom 3's name of the key (D3KeyName) pressed while BindWaiting: it
      runs the command from now on (again: it doesn't any more);
      BACKSPACE takes the command's keys away, ESCAPE leaves them }
    procedure BindKey(const KeyName: String);
    { g_fov's value when the setting is 0 (the look's default) }
    property DefaultFov: Integer read FDefaultFov write FDefaultFov;
    { the saved games, newest first: the names, the titles shown, the
      details (the date and the map) }
    procedure SetSaves(const Names, Titles, Infos: TStrings);
    { a screen by its name (root, campaign, newgame, difficulty, load, save,
      settings, controls, gameoptions, system, bindings, credits), an option of the shown screen, the bar's (title root) }
    function SelectScreen(const AName: String): Boolean;
    procedure SelectOption(const Index: Integer);
    procedure FocusOption(const Index: Integer);
    property Movie: TD3Swf read FMovie;
    { the dialog movie (nil without it) and its draws over the menu's }
    property Dialog: TD3SwfDialog read FDialog;
    procedure RecordDialog(const Width, Height: Integer; const List: TSwfDrawList);
    { a dialog is shown: choose its option Index (demo scripts) }
    procedure DialogSelect(const Index: Integer);
    property InGame: Boolean read FInGame;
    property Closed: Boolean read FClosed;
    property OnCommand: TSwfMenuCommandEvent read FOnCommand write FOnCommand;
    { the log line of what is shown }
    function Describe: String;
  end;

{ The start map and the skill of BFG's new game types (MenuHandler_Shell's
  StartGame): 0 Doom 3, 1 Resurrection of Evil, 2 the Lost Mission }
function SwfMenuNewGameMap(const GameType: Integer): String;

{ The settings pages' bars (0..100) and this port's settings:
  idMenuScreen_Shell_SystemOptions' volume (the square of the loudness, 0:
  s_volume_dB -40, ApplySoundVolume's silence) and _Controls' mouse speed
  (in_mouseSpeed 0.25..4, our sensitivity / 5) }
function SwfVolumePercent(const Db: Single): Single;
function SwfVolumeDb(const Percent: Single): Single;
function SwfSensitivityPercent(const Sensitivity: Single): Single;
function SwfSensitivity(const Percent: Single): Single;

implementation

uses
  Math, CastleLog, CastleUtils,
  Doom3Decls, Doom3Gui, Doom3Settings;

type
  TBindRow = record
    Display, Bind: String;
  end;

const
  { MenuScreen_Shell_Bindings' keyboardBinds with this port's commands
    (Doom3Settings, TViewPlay.RunBind): its weapon impulses are the
    player def's slots like Doom 3 BFG's ("#str_02114" says Next Weapon,
    _impulse14), the flashlight is _impulse11; no chat }
  BindRows: array [0..35] of TBindRow = (
    (Display: '#str_02090'; Bind: ''),
    (Display: '#str_02100'; Bind: '_forward'),
    (Display: '#str_02101'; Bind: '_back'),
    (Display: '#str_02102'; Bind: '_moveLeft'),
    (Display: '#str_02103'; Bind: '_moveRight'),
    (Display: '#str_02104'; Bind: '_moveUp'),
    (Display: '#str_02105'; Bind: '_moveDown'),
    (Display: '#str_02106'; Bind: '_left'),
    (Display: '#str_02107'; Bind: '_right'),
    (Display: '#str_02109'; Bind: '_speed'),
    (Display: '#str_02095'; Bind: ''),
    (Display: '#str_02112'; Bind: '_attack'),
    (Display: '#str_02114'; Bind: '_impulse14'),
    (Display: '#str_02113'; Bind: '_impulse15'),
    (Display: '#str_02115'; Bind: '_impulse13'),
    (Display: '#str_swf_action_use'; Bind: '_use'),
    (Display: '#str_02116'; Bind: '_lookUp'),
    (Display: '#str_02117'; Bind: '_lookDown'),
    (Display: '#str_02121'; Bind: '_impulse19'),
    (Display: '#str_02093'; Bind: ''),
    (Display: '#str_00100177'; Bind: '_impulse0'),
    (Display: '#str_00100178'; Bind: '_impulse2'),
    (Display: '#str_00100179'; Bind: '_impulse3'),
    (Display: '#str_00100180'; Bind: '_impulse5'),
    (Display: '#str_00100181'; Bind: '_impulse6'),
    (Display: '#str_00100182'; Bind: '_impulse7'),
    (Display: '#str_00100183'; Bind: '_impulse8'),
    (Display: '#str_00100184'; Bind: '_impulse9'),
    (Display: '#str_00100185'; Bind: '_impulse10'),
    (Display: '#str_swf_soulcube_artifact'; Bind: '_impulse12'),
    (Display: '#str_00100187'; Bind: '_impulse11'),
    (Display: '#str_04065'; Bind: ''),
    (Display: '#str_04067'; Bind: 'savegame quick'),
    (Display: '#str_04068'; Bind: 'loadgame quick'),
    (Display: '#str_04069'; Bind: 'screenshot'),
    (Display: 'Show FPS'; Bind: 'togglefps')
  );

type
  TCreditRow = record
    { 3 the heading, 2 a subheading, 1 a title, 0 an entry }
    Kind: Integer;
    Text: String;
  end;

const
  { this port's credits (Doom 3 BFG's list of names is in its source code,
    not in its data) }
  CreditRows: array [0..23] of TCreditRow = (
    (Kind: 3; Text: 'CASTLE DOOM 3'),
    (Kind: -1; Text: ''),
    (Kind: 2; Text: 'DOOM 3 ON CASTLE GAME ENGINE'),
    (Kind: -1; Text: ''),
    (Kind: 1; Text: 'Programming'),
    (Kind: 0; Text: 'Castle Doom 3 developers'),
    (Kind: -1; Text: ''),
    (Kind: 1; Text: 'Engine'),
    (Kind: 0; Text: 'Castle Game Engine'),
    (Kind: 0; Text: 'Michalis Kamburelis and contributors'),
    (Kind: -1; Text: ''),
    (Kind: 1; Text: 'Compiler'),
    (Kind: 0; Text: 'Free Pascal'),
    (Kind: -1; Text: ''),
    (Kind: 1; Text: 'Reference ports'),
    (Kind: 0; Text: 'dhewm3'),
    (Kind: 0; Text: 'Chocolate DOOM-3-BFG'),
    (Kind: -1; Text: ''),
    (Kind: 2; Text: 'DOOM 3 BFG EDITION'),
    (Kind: -1; Text: ''),
    (Kind: 1; Text: 'Game, data and source code'),
    (Kind: 0; Text: 'id Software'),
    (Kind: -1; Text: ''),
    (Kind: 0; Text: 'Thank you for playing')
  );
  CreditLines = 16;
  { s_volume_dB of the slider's 0 (ApplySoundVolume: silence) }
  VolumeSilenceDb = -40;

function SwfMenuNewGameMap(const GameType: Integer): String;
begin
  case GameType of
    1: Result := 'game/erebus1';
    2: Result := 'game/le_enpro1';
    else Result := 'game/mars_city1';
  end;
end;

function SwfVolumePercent(const Db: Single): Single;
begin
  Result := 100 * Sqr(1 - EnsureRange(Db, VolumeSilenceDb, 0) / VolumeSilenceDb);
end;

function SwfVolumeDb(const Percent: Single): Single;
begin
  { to a tenth of a dB }
  Result := Round((VolumeSilenceDb - Sqrt(EnsureRange(Percent, 0, 100) / 100) * VolumeSilenceDb) * 10) / 10;
end;

function SwfSensitivityPercent(const Sensitivity: Single): Single;
begin
  Result := EnsureRange((Sensitivity / 5 - 0.25) / (4 - 0.25) * 100, 0, 100);
end;

function SwfSensitivity(const Percent: Single): Single;
begin
  { to a hundredth }
  Result := Round((0.25 + EnsureRange(Percent, 0, 100) / 100 * 3.75) * 5 * 100) / 100;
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
  FDefaultFov := 80;
end;

destructor TD3SwfMenu.Destroy;
begin
  FreeAndNil(FMovie);
  FreeAndNil(FTargets);
  FreeAndNil(FItemStates);
  FreeAndNil(FSaveNames);
  FreeAndNil(FSaveTitles);
  FreeAndNil(FSaveInfos);
  FreeAndNil(FDialog);
  inherited;
end;

procedure TD3SwfMenu.Ask(const Title, Message: String; const Texts, Actions: array of String;
  const Cancel: Integer);
begin
  if FDialog = nil then
  begin
    if Length(Actions) > 0 then
      RunAction(Actions[0]);
    Exit;
  end;
  FDialog.Show(Title, Message, Texts, Actions, Cancel);
end;

procedure TD3SwfMenu.DialogAction(const Action: String);
begin
  RunAction(Action);
  FDirty := True;
end;

procedure TD3SwfMenu.RecordDialog(const Width, Height: Integer; const List: TSwfDrawList);
begin
  if (FDialog <> nil) and FDialog.Active then
    FDialog.RecordDraws(Width, Height, List);
end;

procedure TD3SwfMenu.DialogSelect(const Index: Integer);
begin
  if (FDialog <> nil) and FDialog.Active then
    FDialog.Select(Index);
end;

function TD3SwfMenu.Load(const InGame: Boolean): Boolean;
const
  Natives: array [0..6] of String = ('inhibitControl', 'useInhibit', 'playSound', 'stopSounds',
    'precacheSound', 'refreshCarousel', 'updateMenuDisplay');
var
  N: String;
begin
  FInGame := InGame;
  { the natives before the load: the first frame's actions call them }
  for N in Natives do
    FMovie.SetNative(N, @Ignore);
  FMovie.SetNative('closeMenu', @CloseMenu);
  FMovie.SetNative('updateCredits', @UpdateCreditsNative);
  FMovie.SetNative('getPlatform', @GetPlatform);
  FMovie.SetNative('getTruePlatform', @GetPlatform);
  if InGame then
    Result := FMovie.Load('generated/swf/pause.bswf')
  else
    Result := FMovie.Load('generated/swf/shell.bswf');
  { idCommonDialog::Init }
  if Result and (FDialog = nil) then
  begin
    FDialog := TD3SwfDialog.Create;
    if FDialog.Load then
      FDialog.OnAction := @DialogAction
    else
      FreeAndNil(FDialog);
  end;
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

procedure TD3SwfMenu.UpdateCreditsNative(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  { the options' "roll" ended: the next line }
  UpdateCredits;
end;

procedure TD3SwfMenu.UpdateCredits;
var
  Options, Item: TSwfSpriteInstance;
  I, N, K: Integer;
  S: String;

  procedure Line(const AName: String; const Kind: Integer);
  var
    T: TSwfTextInstance;
    Shown: String;
  begin
    T := Item.NestedText([AName]);
    if T = nil then
      Exit;
    if K = Kind then
      Shown := S
    else
      Shown := '';
    if T.Text <> Shown then
      T.SetText(Shown);
    T.SetStrokeInfo(True);
  end;

begin
  { idMenuScreen_Shell_Credits::UpdateCredits: 16 lines, the newest at
    item0's place... item15 the oldest; a roll moves them up a line; back
    to the root once the last line has rolled away }
  if (FActive <> ScCredits) and (FNext <> ScCredits) then
    Exit;
  if FCreditIndex >= Length(CreditRows) + CreditLines then
  begin
    SelectScreen('root');
    Exit;
  end;
  Options := Sprite(['menuCredits', 'info', 'options']);
  if Options <> nil then
  begin
    for I := CreditLines - 1 downto 0 do
    begin
      Item := Options.Nested(['item' + IntToStr(CreditLines - 1 - I)]);
      if Item = nil then
        Continue;
      N := FCreditIndex - I;
      K := -1;
      S := '';
      if (N >= 0) and (N < Length(CreditRows)) then
      begin
        K := CreditRows[N].Kind;
        S := CreditRows[N].Text;
      end;
      Line('heading', 3);
      Line('subHeading', 2);
      Line('title', 1);
      Line('entry', 0);
    end;
    PlayLabel(Options, 'roll');
  end;
  Inc(FCreditIndex);
end;

procedure TD3SwfMenu.UpdateBindings;
var
  I: Integer;
  K, Keys: String;
begin
  { idMenuScreen_Shell_Bindings::UpdateBindingDisplay: the keys of each
    command, upper case }
  FOptions := nil;
  for I := 0 to High(BindRows) do
  begin
    Keys := '';
    if BindRows[I].Bind <> '' then
      for K in Settings.KeysOf(BindRows[I].Bind) do
        if Keys = '' then
          Keys := K
        else
          Keys := Keys + ', ' + K;
    AddOption(BindRows[I].Display, '', Iff(BindRows[I].Bind = '', '', 'bind ' + BindRows[I].Bind));
    FOptions[High(FOptions)].Heading := BindRows[I].Bind = '';
    FOptions[High(FOptions)].Keys := UpperCase(Keys);
  end;
end;

function TD3SwfMenu.ControlValue(const Setting: String): String;
begin
  Result := '';
  case Setting of
    'fov':
      if Round(StrToFloatDef(GuiCvar('g_fov', '0'), 0, DefaultFormatSettings)) > 0 then
        Result := IntToStr(Round(StrToFloatDef(GuiCvar('g_fov', '0'), 0, DefaultFormatSettings)))
      else
        Result := IntToStr(FDefaultFov);
    'antialiasing':
      if Settings.Float('r_multisamples', 0) >= 2 then
        Result := Format('%dx', [Round(Settings.Float('r_multisamples', 0))])
      else
        Result := '#str_swf_disabled';
    'checkpoints': Result := Iff(Settings.Bool('g_checkpoints', True), '1', '0');
    'alwaysrun': Result := Iff(Settings.Bool('in_alwaysrun', False), '1', '0');
    'invertmouse': Result := Iff(Settings.Float('m_pitch', 0.022) < 0, '1', '0');
    'fullscreen': Result := Iff(Settings.Bool('r_fullscreen', False), '1', '0');
    'shadows': Result := Iff(Settings.Bool('r_shadows', True), '1', '0');
  end;
end;

function TD3SwfMenu.ControlPercent(const Setting: String): Single;
begin
  case Setting of
    'sensitivity': Result := SwfSensitivityPercent(Settings.Float('sensitivity', 5));
    'volume': Result := SwfVolumePercent(Settings.Float('s_volume_db', 0));
    else Result := 0;
  end;
end;

procedure TD3SwfMenu.Adjust(const Index, Dir: Integer);
const
  Fovs: array [0..4] of Integer = (80, 85, 90, 95, 100);
  Samples: array [0..4] of Integer = (0, 2, 4, 8, 16);
var
  Setting: String;
  I: Integer;
  P: Single;

  procedure Toggle(const Cvar: String; const Default: Boolean);
  begin
    SetGuiCvar(Cvar, Iff(Settings.Bool(Cvar, Default), '0', '1'));
  end;

  { the next of Values after Current (wrapping) }
  function Step(const Values: array of Integer; const Current: Integer): Integer;
  var
    J, Best: Integer;
  begin
    Best := 0;
    for J := 0 to High(Values) do
      if Abs(Values[J] - Current) < Abs(Values[Best] - Current) then
        Best := J;
    Result := Values[(Best + Dir + Length(Values)) mod Length(Values)];
  end;

begin
  if (Index < 0) or (Index >= Length(FOptions)) or (FOptions[Index].Kind = OkButton) then
    Exit;
  Setting := FOptions[Index].Setting;
  case Setting of
    'fov':
      begin
        I := Round(StrToFloatDef(GuiCvar('g_fov', '0'), 0, DefaultFormatSettings));
        if I <= 0 then
          I := FDefaultFov;
        SetGuiCvar('g_fov', IntToStr(Step(Fovs, I)));
      end;
    'antialiasing':
      SetGuiCvar('r_multisamples', IntToStr(Step(Samples, Round(Settings.Float('r_multisamples', 0)))));
    'checkpoints': Toggle('g_checkpoints', True);
    'alwaysrun': Toggle('in_alwaysrun', False);
    'fullscreen': Toggle('r_fullscreen', False);
    'shadows': Toggle('r_shadows', True);
    'invertmouse':
      begin
        { the sign of the text (no float's digits) }
        Setting := Trim(GuiCvar('m_pitch', '0.022'));
        if Copy(Setting, 1, 1) = '-' then
          SetGuiCvar('m_pitch', Copy(Setting, 2, MaxInt))
        else
          SetGuiCvar('m_pitch', '-' + Setting);
      end;
    'sensitivity':
      begin
        P := EnsureRange(Round(ControlPercent(Setting)) + 5 * Dir, 0, 100);
        SetGuiCvar('sensitivity', FloatToStrDot(SwfSensitivity(P)));
      end;
    'volume':
      begin
        P := EnsureRange(Round(ControlPercent(Setting)) + 5 * Dir, 0, 100);
        SetGuiCvar('s_volume_db', FloatToStrDot(SwfVolumeDb(P)));
      end;
  end;
  FDirty := True;
end;

procedure TD3SwfMenu.BindKey(const KeyName: String);
var
  K: String;
  Had: Boolean;
begin
  { idMenuHandler_Shell's wait for a binding }
  if not FBindWait or (KeyName = '') then
    Exit;
  FBindWait := False;
  FIgnoreUntilUp := True;
  K := UpperCase(KeyName);
  if K = 'ESCAPE' then
    WritelnLog('Doom3SwfMenu', 'Binding "%s" left as it was', [FBindCommand])
  else
  if K = 'BACKSPACE' then
  begin
    Settings.Unbind(FBindCommand);
    WritelnLog('Doom3SwfMenu', 'Unbound "%s"', [FBindCommand]);
    Command('binds');
  end else
  begin
    Had := SameText(Settings.CommandOf(K), FBindCommand);
    { GDM_BINDING_ALREDY_SET: the key does something else }
    if not Had and (Settings.CommandOf(K) <> '') and (FDialog <> nil) then
    begin
      Ask('', '#str_dlg_pc_bind_exists', ['#STR_SWF_ACCEPT', '#STR_SWF_CANCEL'],
        ['rebind ' + K + ' ' + FBindCommand, ''], 1);
      FDirty := True;
      Exit;
    end;
    if Had then
      Settings.Bind(K, '')
    else
      Settings.Bind(K, FBindCommand);
    WritelnLog('Doom3SwfMenu', '%s %s %s "%s" (%s)', [Iff(Had, 'Unbound', 'Bound'), K,
      Iff(Had, 'from', 'to'), FBindCommand, Settings.KeysText(FBindCommand)]);
    Command('binds');
  end;
  if FActive = ScBindings then
    UpdateBindings;
  FDirty := True;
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
    ScControls: Result := 'menuControls';
    ScGameOptions: Result := 'menuGameOptions';
    ScSystem: Result := 'menuSystemOptions';
    ScBindings: Result := 'menuBindings';
    ScCredits: Result := 'menuCredits';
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
    ScBindings: Result := 14;
    ScCredits: Result := 0;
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

  procedure Control(const Text: String; const Kind: Integer; const Setting: String);
  begin
    AddOption(Text, '', '');
    FOptions[High(FOptions)].Kind := Kind;
    FOptions[High(FOptions)].Setting := Setting;
  end;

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
          AddOption('#str_swf_exit_game', '#str_swf_exit_game_desc', 'ask exit');
        end else
        begin
          AddOption('#str_04106', '#str_swf_resume_desc', 'cmd resume');
          AddOption('#str_02179', '#str_02211', 'screen save');
          AddOption('#str_02187', '#str_02213', 'screen load');
          AddOption('#str_swf_settings', '#str_02206', 'screen settings');
          AddOption('#str_swf_exit_game', '#str_swf_exit_game_desc', 'ask exit');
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
        AddOption('#str_04158', '#str_02166', 'screen controls');
        AddOption('#str_02401', '#str_02168', 'screen gameoptions');
        AddOption('#str_04160', '#str_02170', 'screen system');
      end;
    ScControls:
      begin
        { idMenuScreen_Shell_Controls on PC: the keyboard's page, the
          mouse (no gamepad) }
        AddOption('#str_swf_keyboard', '', 'screen bindings');
        Control('#str_swf_invert_mouse', OkToggle, 'invertmouse');
        Control('#str_swf_mouse_sens', OkBar, 'sensitivity');
      end;
    ScGameOptions:
      begin
        { idMenuScreen_Shell_GameOptions: what this port has of it }
        Control('#str_swf_fov', OkText, 'fov');
        Control('#str_swf_checkpoints', OkToggle, 'checkpoints');
        Control('#str_04102', OkToggle, 'alwaysrun');
      end;
    ScSystem:
      begin
        { idMenuScreen_Shell_SystemOptions: the window, anti-aliasing (on
          the next start), this port's shadows, the volume }
        Control('#str_02154', OkToggle, 'fullscreen');
        Control('#str_04128', OkText, 'antialiasing');
        Control('Shadows', OkToggle, 'shadows');
        Control('#str_02163', OkBar, 'volume');
      end;
    ScBindings: UpdateBindings;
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
  FBar[3].Action := 'screen credits';
  FBar[4].Text := '#str_swf_quit';
  FBar[4].Desc := '#str_01976';
  FBar[4].Action := 'ask quit';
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
    lists (shown by some, kept by others), the large one behind the saves,
    the bindings and the credits; the logo when neither }
  Frame('smallFrame', (Next in [ScCampaign, ScDifficulty, ScSettings, ScControls]) or
    (FSmallFrame and (Next in [ScNewGame, ScGameOptions, ScSystem])), FSmallFrame);
  Frame('smallFrameMP', Next in [ScLoad, ScSave, ScBindings, ScCredits], FLargeFrame);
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
  { the difficulty's medium, the bindings' first command }
  if Index in [ScDifficulty, ScBindings] then
    FFocus := 1;
  FItemStates.Clear;
  FHelpText := '';
  FBindWait := False;
  Sp := ScreenSprite(Index);
  if Sp = nil then
    Exit;
  Sp.SetVisible(True);
  case Transition of
    TrSimple: PlayLabel(Sp, 'rollOn');
    TrAdvance: PlayLabel(Sp, 'rollOnFront');
    else PlayLabel(Sp, 'rollOnBack');
  end;
  if Index = ScCredits then
  begin
    FCreditIndex := 0;
    UpdateCredits;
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
    '#str_04088', '#str_02187', '#str_02179', '#str_swf_settings', '#str_04158',
    '#str_02129', '#str_00183', '#str_swf_controls_keyboard', '#str_02218');
var
  Scr, Options, Item, Sp, TypeSp: TSwfSpriteInstance;
  I, N, Code, Frame: Integer;
  BackLabel, Info, Value: String;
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
      TypeSp := Item.Nested(['type']);
      if TypeSp = nil then
      begin
        SetTxt(Item, ['label0', 'txtVal'], FOptions[N].Text);
        { the bindings: the keys beside the command }
        if FActive = ScBindings then
          SetTxt(Item, ['label1', 'txtVal'], FOptions[N].Keys);
        Continue;
      end;
      { idMenuWidget_ControlButton::Update: the type's frame, the label,
        the value; less / more only beside a value }
      if TypeSp.CurrentFrame <> FOptions[N].Kind + 1 then
        TypeSp.StopFrame(FOptions[N].Kind + 1);
      SetTxt(TypeSp, ['label0', 'txtVal'], FOptions[N].Text);
      case FOptions[N].Kind of
        OkBar:
          begin
            Sp := TypeSp.Nested(['sliderBar']);
            if Sp <> nil then
            begin
              Frame := 1 + Round(ControlPercent(FOptions[N].Setting));
              if Sp.CurrentFrame <> Frame then
                Sp.StopFrame(Frame);
            end;
          end;
        OkText, OkToggle:
          begin
            Value := ControlValue(FOptions[N].Setting);
            if FOptions[N].Kind = OkToggle then
              Value := Iff(Value = '1', '#str_swf_enabled', '#str_swf_disabled');
            SetTxt(TypeSp, ['sliderText', 'txtVal'], Value);
          end;
      end;
      Sp := Item.Nested(['btnLess']);
      if Sp <> nil then
      begin
        Sp.SetVisible(FOptions[N].Kind <> OkButton);
        Bind(Sp, KindLess * 100 + I);
      end;
      Sp := Item.Nested(['btnMore']);
      if Sp <> nil then
      begin
        Sp.SetVisible(FOptions[N].Kind <> OkButton);
        Bind(Sp, KindMore * 100 + I);
      end;
    end;
  { the bindings: the blinder over the row waiting for its key, the
    restore button }
  if FActive = ScBindings then
  begin
    Sp := Scr.Nested(['info', 'blinder']);
    if Sp <> nil then
    begin
      Sp.SetVisible(FBindWait);
      if FBindWait and (Sp.CurrentFrame <> FFocus - FOffset + 1) then
        Sp.StopFrame(FFocus - FOffset + 1);
    end;
    Sp := Scr.Nested(['info', 'rebind']);
    if Sp <> nil then
      Sp.SetVisible(FBindWait);
    Sp := Scr.Nested(['info', 'btnRestore']);
    if Sp <> nil then
    begin
      Sp.SetVisible(not FBindWait);
      Bind(Sp, KindRestore * 100);
      SetTxt(Sp, ['label0', 'txtVal'], '#str_swf_restore_defaults');
    end;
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
    ScControls, ScGameOptions, ScSystem: BackLabel := '#str_swf_settings';
    ScBindings: BackLabel := '#str_04158';
    ScCredits: BackLabel := '#str_02305';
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
  Names: array [0..11] of String = ('root', 'campaign', 'newgame', 'difficulty', 'load', 'save', 'settings',
    'controls', 'gameoptions', 'system', 'bindings', 'credits');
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
    { idCommonDialog's questions (GDM_QUIT_GAME, GDM_SP_QUIT_SAVE) }
    'ask':
      if Arg = 'quit' then
        Ask('#str_01975', '#str_dlg_confirm_quit', ['#STR_SWF_ACCEPT', '#STR_SWF_CANCEL'],
          ['cmd quit', ''], 1)
      else
      if Arg = 'exit' then
        Ask('#str_04215', '#str_dlg_quit_progress_lost', ['#STR_SWF_ACCEPT', '#STR_SWF_CANCEL'],
          ['cmd exit', ''], 1);
    'load':
      begin
        N := StrToIntDef(Arg, -1);
        if (N >= 0) and (N < FSaveNames.Count) then
        begin
          { GDM_SP_LOAD_SAVE: the game's progress would be lost }
          if FInGame and not FDead then
            Ask('#str_02187', '#str_dlg_360_load_request', ['#STR_SWF_ACCEPT', '#STR_SWF_CANCEL'],
              ['loadnow ' + Arg, ''], 1)
          else
            Command('loadgame ' + FSaveNames[N]);
        end;
      end;
    'loadnow':
      begin
        N := StrToIntDef(Arg, -1);
        if (N >= 0) and (N < FSaveNames.Count) then
          Command('loadgame ' + FSaveNames[N]);
      end;
    'save':
      begin
        N := StrToIntDef(Arg, -1);
        { GDM_OVERWRITE_SAVE }
        if (N >= 0) and (N < FSaveNames.Count) then
          Ask('#str_02306', '#str_dlg_overwrite_save', ['#STR_SWF_ACCEPT', '#STR_SWF_CANCEL'],
            ['saveover ' + Arg, ''], 1)
        else
          Command('savegame');
      end;
    'saveover':
      begin
        N := StrToIntDef(Arg, -1);
        if (N >= 0) and (N < FSaveNames.Count) then
          Command('savegame ' + FSaveNames[N]);
      end;
    'restore':
      begin
        { idMenuScreen_Shell_Bindings::HandleRestoreDefaults }
        Settings.DefaultBinds;
        WritelnLog('Doom3SwfMenu', 'Key bindings restored to the defaults');
        Command('binds');
        if FActive = ScBindings then
          UpdateBindings;
      end;
    'rebind':
      begin
        { Arg: the key, then the command }
        P := Pos(' ', Arg);
        if P > 0 then
        begin
          Settings.Bind(Copy(Arg, 1, P - 1), Copy(Arg, P + 1, MaxInt));
          WritelnLog('Doom3SwfMenu', 'Bound %s to "%s" (%s)', [Copy(Arg, 1, P - 1),
            Copy(Arg, P + 1, MaxInt), Settings.KeysText(Copy(Arg, P + 1, MaxInt))]);
          Command('binds');
          if FActive = ScBindings then
            UpdateBindings;
        end;
      end;
    'bind':
      begin
        { idMenuScreen_Shell_Bindings: the row's next key }
        FBindWait := True;
        FBindCommand := Arg;
        WritelnLog('Doom3SwfMenu', 'Waiting for a key for "%s"', [Arg]);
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
    ScCampaign, ScSettings, ScCredits: SelectScreen('root');
    ScControls, ScGameOptions, ScSystem: SelectScreen('settings');
    ScBindings: SelectScreen('controls');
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
  until not (FOptions[I].Disabled or FOptions[I].Heading) or (I = FFocus);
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
  if (Index < 0) or (Index >= Length(FOptions)) or FOptions[Index].Disabled or
     FOptions[Index].Heading then
    Exit;
  FocusOption(Index);
  { a value: the press changes it (a bar's goes up) }
  if FOptions[Index].Kind <> OkButton then
    Adjust(Index, 1)
  else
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
    KindLess, KindMore:
      begin
        FocusOption(FOffset + Code mod 100);
        Adjust(FOffset + Code mod 100, Iff(Code div 100 = KindLess, -1, 1));
      end;
    KindRestore:
      { idMenuScreen_Shell_Bindings::HandleRestoreDefaults: GDM_BINDINGS_RESTORE }
      Ask('', '#str_dlg_bind_restore', ['#STR_SWF_ACCEPT', '#STR_SWF_CANCEL'],
        ['restore', ''], 1);
  end;
end;

function TD3SwfMenu.Key(const K: TKey): Boolean;
begin
  Result := True;
  { the dialog over the menu takes every key }
  if (FDialog <> nil) and FDialog.Active then
  begin
    FDialog.Key(K);
    Exit;
  end;
  if FClosing or (FActive < 0) or (FNext <> FActive) then
    Exit;
  case K of
    keyEscape, keyBackSpace: Back;
    keyArrowUp: MoveFocus(-1);
    keyArrowDown: MoveFocus(1);
    keyArrowLeft:
      if (FActive = ScRoot) and not FInGame then
        MoveFocus(-1)
      else
        Adjust(FFocus, -1);
    keyArrowRight:
      if (FActive = ScRoot) and not FInGame then
        MoveFocus(1)
      else
        Adjust(FFocus, 1);
    keyEnter, keySpace: PressFocused;
    else Result := False;
  end;
end;

procedure TD3SwfMenu.Mouse(const X, Y: Single; const Width, Height: Integer; const Down: Boolean);
var
  Hit, Old: TSwfSpriteInstance;
  Code: Integer;
begin
  if (FDialog <> nil) and FDialog.Active then
  begin
    FDialog.Mouse(X, Y, Width, Height, Down);
    Exit;
  end;
  if FClosing or (FActive < 0) or FBindWait then
    Exit;
  { the button that was just bound: not a click }
  if FIgnoreUntilUp then
  begin
    if not Down then
      FIgnoreUntilUp := False;
    Exit;
  end;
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
        KindLess: Old := Sprite([ScreenName(FActive), 'info', 'options', 'item' + IntToStr(FHover mod 100), 'btnLess']);
        KindMore: Old := Sprite([ScreenName(FActive), 'info', 'options', 'item' + IntToStr(FHover mod 100), 'btnMore']);
        KindRestore: Old := Sprite([ScreenName(FActive), 'info', 'btnRestore']);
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
    { idMenuScreen_Shell_SystemOptions::HideScreen: GDM_GAME_RESTART_REQUIRED
      when a change needs a restart (the anti-aliasing: the window's
      multisampling) }
    if (FActive = ScSystem) and (FShownAntialiasing <> ControlValue('antialiasing')) then
      Ask('', '#str_dlg_game_restart_required', ['#str_00100113'], [''], 0);
    if FNext = ScSystem then
      FShownAntialiasing := ControlValue('antialiasing');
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
  if (FDialog <> nil) and FDialog.Active then
    FDialog.Update(Seconds);
end;

function TD3SwfMenu.Describe: String;
const
  Names: array [-1..ScreenCount - 1] of String = ('none', 'root', 'campaign', 'newgame',
    'difficulty', 'load', 'save', 'settings', 'controls', 'gameoptions', 'system', 'bindings',
    'credits');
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
    begin
      Result := Result + Format(', %d options, focus %d (%s)', [Length(FOptions), FFocus,
        StripColors(D3LangString(FOptions[FFocus].Text))]);
      case FOptions[FFocus].Kind of
        OkBar: Result := Result + Format(' at %d%%', [Round(ControlPercent(FOptions[FFocus].Setting))]);
        OkText: Result := Result + ' = ' + D3LangString(ControlValue(FOptions[FFocus].Setting));
        OkToggle: Result := Result + Iff(ControlValue(FOptions[FFocus].Setting) = '1', ' on', ' off');
      end;
      if FActive = ScBindings then
        Result := Result + Format(' keys "%s"', [FOptions[FFocus].Keys]);
    end;
    if FBindWait then
      Result := Result + ', waiting for a key';
    if FActive = ScCredits then
      Result := Result + Format(', credits line %d of %d', [FCreditIndex, Length(CreditRows)]);
  end;
  if (FDialog <> nil) and FDialog.Active then
    Result := Result + '; ' + FDialog.Describe;
end;

end.
