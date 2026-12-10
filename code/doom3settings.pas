{
  Copyright 2026 castle-doom3 contributors.

  This file is part of "Castle Doom 3".
  It is free software; see the file LICENSE for the license.
}

// The player's settings: the cvars Doom 3's menu edits (its choiceDef /
// sliderDef / editDef windows' "cvar" keys, kept in Doom3Gui's GuiCvars)
// and the key bindings (idKeyInput: a key has one command, like Doom 3's
// "bind"), saved as a Doom 3 style config:
//
//   seta sensitivity "5"
//   bind "W" "_forward"
//
// in <user config>/settings.cfg (SettingsFileName; '' keeps them only in
// memory: autotests, so they stay reproducible).
//
// Key names are Doom 3's ("W", "UPARROW", "MOUSE1", "MWHEELUP"), commands
// its button and impulse names ("_forward", "_attack", "_impulse13") or a
// console command ("savegame quick").
unit Doom3Settings;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, CastleKeysMouse, CastleUIControls;

type
  TD3Settings = class
  strict private
    { "KEY=command", the key names in upper case }
    FBinds: TStringList;
    { the cvars saved (lower case) }
    FSaved: TStringList;
    FDefaults: TStringList;
  public
    { where Load / Save read and write ('': nowhere) }
    FileName: String;
    constructor Create;
    destructor Destroy; override;
    { Doom 3's defaults for the cvars the menu edits (into GuiCvars) and
      this port's default keys }
    procedure SetDefaults;
    procedure DefaultCvars;
    procedure DefaultBinds;
    procedure Load;
    procedure Save;
    { idKeyInput::SetBinding: the key runs this command from now on }
    procedure Bind(const KeyName, Command: String);
    { idKeyInput::UnbindBinding: no key runs this command }
    procedure Unbind(const Command: String);
    { the key's command ('' none) }
    function CommandOf(const KeyName: String): String;
    function KeysOf(const Command: String): TStringArray;
    { idKeyInput::KeysFromBinding: "W or UPARROW" }
    function KeysText(const Command: String): String;
    { a key or mouse button of the command is held }
    function Pressed(const Container: TCastleContainer; const Command: String): Boolean;
    function BindCount: Integer;
    { a cvar as a number / switch }
    function Float(const AName: String; const Default: Single): Single;
    function Bool(const AName: String; const Default: Boolean): Boolean;
  end;

{ Doom 3's name of the key, mouse button or wheel move of an event
  ("W", "UPARROW", "MOUSE1", "MWHEELUP"; '' when it has none). }
function D3KeyName(const Event: TInputPressRelease): String;
function D3KeyNameOfKey(const Key: TKey): String;
{ the key of a name (keyNone: unknown, or a mouse name) }
function D3KeyOfName(const KeyName: String): TKey;
{ a mouse button name ("MOUSE1": left, "MOUSE2": right, "MOUSE3": middle) }
function D3MouseOfName(const KeyName: String; out Button: TCastleMouseButton): Boolean;

var
  Settings: TD3Settings;
  { --mute: the volume setting does nothing }
  SoundMuted: Boolean;

{ Doom 3's screen size of an r_mode (its r_vidModes list, 0 to 8: 320 x 240
  to 1600 x 1200); -1 (or a mode it doesn't know) is r_customWidth x
  r_customHeight. }
procedure D3ModeSize(const Mode: Integer; out Width, Height: Integer);

{ s_volume_dB: the sound engine's volume }
procedure ApplySoundVolume;

implementation

uses
  Math, CastleLog, CastleFilesUtils, CastleUtils, CastleSoundEngine, Doom3Gui, Doom3Lexer;

procedure D3ModeSize(const Mode: Integer; out Width, Height: Integer);
const
  { Doom 3 1.3.1's r_vidModes }
  Modes: array [0..8, 0..1] of Integer = (
    (320, 240), (400, 300), (512, 384), (640, 480), (800, 600),
    (1024, 768), (1152, 864), (1280, 1024), (1600, 1200));
begin
  if (Mode >= Low(Modes)) and (Mode <= High(Modes)) then
  begin
    Width := Modes[Mode, 0];
    Height := Modes[Mode, 1];
  end else
  begin
    Width := Max(320, Round(Settings.Float('r_customwidth', 1600)));
    Height := Max(240, Round(Settings.Float('r_customheight', 900)));
  end;
end;

procedure ApplySoundVolume;
begin
  if SoundMuted then
    Exit;
  { Doom 3's slider goes from -40 dB (off) to 0 }
  if Settings.Float('s_volume_db', 0) <= -40 then
    SoundEngine.Volume := 0
  else
    SoundEngine.Volume := Min(1, Power(10, Settings.Float('s_volume_db', 0) / 20));
end;

function SettingsBindKeys(const Command: String): String;
begin
  Result := Settings.KeysText(Command);
end;

const
  { Doom 3's names of the keys that aren't a letter or a digit }
  KeyNames: array [0..47] of record
    Key: TKey;
    Name: String;
  end = (
    (Key: keyArrowUp; Name: 'UPARROW'), (Key: keyArrowDown; Name: 'DOWNARROW'),
    (Key: keyArrowLeft; Name: 'LEFTARROW'), (Key: keyArrowRight; Name: 'RIGHTARROW'),
    (Key: keySpace; Name: 'SPACE'), (Key: keyEnter; Name: 'ENTER'),
    (Key: keyTab; Name: 'TAB'), (Key: keyEscape; Name: 'ESCAPE'),
    (Key: keyBackSpace; Name: 'BACKSPACE'), (Key: keyShift; Name: 'SHIFT'),
    (Key: keyCtrl; Name: 'CTRL'), (Key: keyAlt; Name: 'ALT'),
    (Key: keyInsert; Name: 'INS'), (Key: keyDelete; Name: 'DEL'),
    (Key: keyHome; Name: 'HOME'), (Key: keyEnd; Name: 'END'),
    (Key: keyPageUp; Name: 'PGUP'), (Key: keyPageDown; Name: 'PGDN'),
    (Key: keyPause; Name: 'PAUSE'), (Key: keyCapsLock; Name: 'CAPSLOCK'),
    (Key: keyLeftBracket; Name: '['), (Key: keyRightBracket; Name: ']'),
    (Key: keySemicolon; Name: 'SEMICOLON'), (Key: keyApostrophe; Name: ''''),
    (Key: keySlash; Name: '/'), (Key: keyBackSlash; Name: 'BACKSLASH'),
    (Key: keyMinus; Name: '-'), (Key: keyEqual; Name: '='),
    (Key: keyComma; Name: ','), (Key: keyPeriod; Name: '.'),
    (Key: keyBackQuote; Name: '`'),
    (Key: keyNumpadPlus; Name: 'KP_PLUS'), (Key: keyNumpadMinus; Name: 'KP_MINUS'),
    (Key: keyNumpadMultiply; Name: 'KP_STAR'), (Key: keyNumpadDivide; Name: 'KP_SLASH'),
    (Key: keyNumpadEnter; Name: 'KP_ENTER'),
    (Key: keyNumpad0; Name: 'KP_INS'), (Key: keyNumpad1; Name: 'KP_END'),
    (Key: keyNumpad2; Name: 'KP_DOWNARROW'), (Key: keyNumpad3; Name: 'KP_PGDN'),
    (Key: keyNumpad4; Name: 'KP_LEFTARROW'), (Key: keyNumpad5; Name: 'KP_5'),
    (Key: keyNumpad6; Name: 'KP_RIGHTARROW'), (Key: keyNumpad7; Name: 'KP_HOME'),
    (Key: keyNumpad8; Name: 'KP_UPARROW'), (Key: keyNumpad9; Name: 'KP_PGUP'),
    (Key: keyNumpadDelete; Name: 'KP_DEL'), (Key: keyPlus; Name: '+')
  );

function D3KeyNameOfKey(const Key: TKey): String;
var
  I: Integer;
begin
  Result := '';
  if Key in [keyA..keyZ] then
    Exit(Chr(Ord('A') + Ord(Key) - Ord(keyA)));
  if Key in [key0..key9] then
    Exit(Chr(Ord('0') + Ord(Key) - Ord(key0)));
  if Key in [keyF1..keyF12] then
    Exit('F' + IntToStr(Ord(Key) - Ord(keyF1) + 1));
  for I := Low(KeyNames) to High(KeyNames) do
    if KeyNames[I].Key = Key then
      Exit(KeyNames[I].Name);
end;

function D3KeyOfName(const KeyName: String): TKey;
var
  N: String;
  I: Integer;
begin
  Result := keyNone;
  N := UpperCase(KeyName);
  if (Length(N) = 1) and (N[1] in ['A'..'Z']) then
    Exit(TKey(Ord(keyA) + Ord(N[1]) - Ord('A')));
  if (Length(N) = 1) and (N[1] in ['0'..'9']) then
    Exit(TKey(Ord(key0) + Ord(N[1]) - Ord('0')));
  if (Length(N) >= 2) and (N[1] = 'F') then
  begin
    I := StrToIntDef(Copy(N, 2, MaxInt), 0);
    if (I >= 1) and (I <= 12) then
      Exit(TKey(Ord(keyF1) + I - 1));
  end;
  for I := Low(KeyNames) to High(KeyNames) do
    if KeyNames[I].Name = N then
      Exit(KeyNames[I].Key);
end;

function D3MouseOfName(const KeyName: String; out Button: TCastleMouseButton): Boolean;
begin
  Result := True;
  Button := buttonLeft;
  case UpperCase(KeyName) of
    'MOUSE1': Button := buttonLeft;
    'MOUSE2': Button := buttonRight;
    'MOUSE3': Button := buttonMiddle;
    else Result := False;
  end;
end;

function D3KeyName(const Event: TInputPressRelease): String;
begin
  Result := '';
  case Event.EventType of
    itKey: Result := D3KeyNameOfKey(Event.Key);
    itMouseButton:
      case Event.MouseButton of
        buttonLeft: Result := 'MOUSE1';
        buttonRight: Result := 'MOUSE2';
        buttonMiddle: Result := 'MOUSE3';
        else ;
      end;
    itMouseWheel:
      if Event.MouseWheel in [mwUp, mwLeft] then
        Result := 'MWHEELUP'
      else
        Result := 'MWHEELDOWN';
    else ;
  end;
end;

constructor TD3Settings.Create;
begin
  inherited Create;
  FBinds := TStringList.Create;
  FSaved := TStringList.Create;
  FDefaults := TStringList.Create;
end;

destructor TD3Settings.Destroy;
begin
  FBinds.Free;
  FSaved.Free;
  FDefaults.Free;
  inherited Destroy;
end;

procedure TD3Settings.DefaultCvars;

  procedure D(const AName, Value: String);
  begin
    FDefaults.Values[AName] := Value;
    if FSaved.IndexOf(AName) < 0 then
      FSaved.Add(AName);
    { quietly: no change notifications for defaults }
    GuiCvars.Values[AName] := Value;
  end;

begin
  { Doom 3's defaults of the cvars its menu shows (lower case names) }
  D('g_decals', '1');
  D('g_showhud', '1');
  D('ui_showgun', '1');
  D('ui_autoreload', '1');
  D('ui_autoswitch', '1');
  D('ui_name', 'Player');
  D('in_alwaysrun', '0');
  { dhewm3's: 1 turns off the autosave at each level's start }
  D('com_disableautosaves', '0');
  D('in_freelook', '1');
  D('m_pitch', '0.022');
  D('m_smooth', '1');
  D('sensitivity', '5');
  { -1: r_customWidth x r_customHeight, the window's size before the
    settings had it }
  D('r_mode', '-1');
  D('r_customwidth', '1600');
  D('r_customheight', '900');
  D('r_fullscreen', '0');
  D('r_brightness', '1');
  { 1: none; above 1 brightens the darks (Doom 3's r_gamma, 0.5 to 3) }
  D('r_gamma', '1');
  D('r_shadows', '1');
  D('r_skipbump', '0');
  D('image_anisotropy', '8');
  D('r_skipspecular', '0');
  D('r_skipnewambient', '0');
  D('r_swapinterval', '1');
  D('r_multisamples', '0');
  D('s_volume_db', '0');
  D('s_numberofspeakers', '2');
  D('s_useeaxreverb', '1');
  D('s_reverse', '0');
  D('com_machinespec', '3');
  { Doom 3 BFG's game options: g_fov 0 is the look's default (80 or 90) }
  D('g_fov', '0');
  D('g_checkpoints', '1');
end;

procedure TD3Settings.DefaultBinds;
var
  I: Integer;
begin
  FBinds.Clear;
  Bind('W', '_forward');
  Bind('UPARROW', '_forward');
  Bind('S', '_back');
  Bind('DOWNARROW', '_back');
  Bind('A', '_moveLeft');
  Bind('D', '_moveRight');
  Bind('LEFTARROW', '_left');
  Bind('RIGHTARROW', '_right');
  Bind('SPACE', '_moveUp');
  Bind('C', '_moveDown');
  Bind('SHIFT', '_speed');
  Bind('CTRL', '_attack');
  Bind('MOUSE1', '_attack');
  Bind('PGDN', '_lookUp');
  Bind('DEL', '_lookDown');
  { the weapons: 1 is the fists (Doom 3's _impulse0)... }
  for I := 1 to 9 do
    Bind(IntToStr(I), '_impulse' + IntToStr(I - 1));
  Bind('0', '_impulse9');
  Bind('Q', '_impulse10');
  Bind('F', '_impulse11');
  Bind('R', '_impulse13');
  Bind('MWHEELDOWN', '_impulse14');
  Bind('MWHEELUP', '_impulse15');
  Bind('TAB', '_impulse19');
  { ours: use (doors and panels a click doesn't reach), the FPS label }
  Bind('E', '_use');
  Bind('F5', 'togglefps');
  Bind('F6', 'savegame quick');
  Bind('F9', 'loadgame quick');
  Bind('F12', 'screenshot');
end;

procedure TD3Settings.SetDefaults;
begin
  DefaultCvars;
  DefaultBinds;
end;

procedure TD3Settings.Bind(const KeyName, Command: String);
var
  K: String;
begin
  K := UpperCase(Trim(KeyName));
  if K = '' then
    Exit;
  if Trim(Command) = '' then
  begin
    if FBinds.IndexOfName(K) >= 0 then
      FBinds.Delete(FBinds.IndexOfName(K));
  end else
    FBinds.Values[K] := Trim(Command);
end;

procedure TD3Settings.Unbind(const Command: String);
var
  I: Integer;
begin
  for I := FBinds.Count - 1 downto 0 do
    if SameText(FBinds.ValueFromIndex[I], Trim(Command)) then
      FBinds.Delete(I);
end;

function TD3Settings.CommandOf(const KeyName: String): String;
begin
  if KeyName = '' then
    Exit('');
  Result := FBinds.Values[UpperCase(KeyName)];
end;

function TD3Settings.KeysOf(const Command: String): TStringArray;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to FBinds.Count - 1 do
    if SameText(FBinds.ValueFromIndex[I], Trim(Command)) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := FBinds.Names[I];
    end;
end;

function TD3Settings.KeysText(const Command: String): String;
var
  K: String;
begin
  Result := '';
  for K in KeysOf(Command) do
    if Result = '' then
      Result := K
    else
      Result := Result + ' or ' + K;
end;

function TD3Settings.Pressed(const Container: TCastleContainer; const Command: String): Boolean;
var
  K: String;
  Key: TKey;
  Button: TCastleMouseButton;
begin
  Result := False;
  for K in KeysOf(Command) do
  begin
    if D3MouseOfName(K, Button) then
    begin
      if Button in Container.MousePressed then
        Exit(True);
    end else
    begin
      Key := D3KeyOfName(K);
      if (Key <> keyNone) and Container.Pressed[Key] then
        Exit(True);
    end;
  end;
end;

function TD3Settings.BindCount: Integer;
begin
  Result := FBinds.Count;
end;

function TD3Settings.Float(const AName: String; const Default: Single): Single;
begin
  Result := StrToFloatDef(GuiCvar(AName, ''), Default, DefaultFormatSettings);
end;

function TD3Settings.Bool(const AName: String; const Default: Boolean): Boolean;
begin
  Result := Float(AName, Ord(Default)) <> 0;
end;

procedure TD3Settings.Load;
var
  Lines: TStringList;
  Line, Word1, A, B: String;
  Lexer: TDoom3Lexer;
  Cvars, Binds: Integer;
  HadBinds: Boolean;
begin
  if (FileName = '') or not FileExists(FileName) then
    Exit;
  Cvars := 0;
  Binds := 0;
  HadBinds := False;
  Lines := TStringList.Create;
  try
    try
      Lines.LoadFromFile(FileName);
      for Line in Lines do
      begin
        Lexer := TDoom3Lexer.Create(Line);
        try
          Word1 := LowerCase(Lexer.NextStr);
          A := Lexer.NextStr;
          B := Lexer.NextStr;
        finally
          Lexer.Free;
        end;
        if (Word1 = 'seta') and (A <> '') then
        begin
          GuiCvars.Values[LowerCase(A)] := B;
          { an empty value: TStrings.Values would drop the name }
          if (B = '') and (GuiCvars.IndexOfName(LowerCase(A)) < 0) then
            GuiCvars.Add(LowerCase(A) + '=');
          Inc(Cvars);
        end else
        if (Word1 = 'unbindall') then
        begin
          FBinds.Clear;
          HadBinds := True;
        end else
        if (Word1 = 'bind') and (A <> '') then
        begin
          { the file has every bind: the defaults go with the first }
          if not HadBinds then
            FBinds.Clear;
          HadBinds := True;
          Bind(A, B);
          Inc(Binds);
        end;
      end;
      WritelnLog('Doom3Settings', 'Settings: %d cvars, %d binds from "%s"', [Cvars, Binds, FileName]);
    except
      on E: Exception do
        WritelnWarning('Doom3Settings', 'Cannot read "%s": %s', [FileName, E.Message]);
    end;
  finally
    Lines.Free;
  end;
end;

procedure TD3Settings.Save;
var
  Lines: TStringList;
  I: Integer;
begin
  if FileName = '' then
    Exit;
  Lines := TStringList.Create;
  try
    Lines.Add('// Castle Doom 3 settings: written by the game');
    for I := 0 to FSaved.Count - 1 do
      Lines.Add(Format('seta %s "%s"', [FSaved[I], GuiCvar(FSaved[I], FDefaults.Values[FSaved[I]])]));
    Lines.Add('unbindall');
    for I := 0 to FBinds.Count - 1 do
      Lines.Add(Format('bind "%s" "%s"', [FBinds.Names[I], FBinds.ValueFromIndex[I]]));
    try
      ForceDirectories(ExtractFileDir(FileName));
      Lines.SaveToFile(FileName);
    except
      on E: Exception do
        WritelnWarning('Doom3Settings', 'Cannot write "%s": %s', [FileName, E.Message]);
    end;
  finally
    Lines.Free;
  end;
end;

initialization
  Settings := TD3Settings.Create;
  Settings.SetDefaults;
  GuiBindKeys := @SettingsBindKeys;
finalization
  FreeAndNil(Settings);
end.
