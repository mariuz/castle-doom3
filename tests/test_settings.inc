{ The player's settings (Doom3Settings): the menu's cvars and the key
  bindings, their config file, and the GUI windows that edit them (a
  bindDef, an editDef whose text is a GUI state key, choices reading their
  cvars again). }

procedure TestSettings;
var
  S: TD3Settings;
  Cfg: String;
  Gui: TD3Gui;
  W: TD3GuiWindow;
  Keys: TStringArray;
  Button: TCastleMouseButton;
  W1, H1: Integer;
begin
  WritelnLog('Tests', 'Settings');
  { earlier tests may have cleared the GUI cvars }
  Settings.DefaultCvars;
  { the global one has the defaults: the menu's cvars, this port's keys }
  CheckEquals('5', GuiCvar('sensitivity', ''), 'the sensitivity cvar defaults to Doom 3''s 5');
  CheckEquals('1', GuiCvar('g_showhud', ''), 'g_showHud defaults to 1');
  Check(Settings.Bool('r_shadows', False), 'r_shadows is on by default');
  CheckNear(0.022, Settings.Float('m_pitch', 0), 'm_pitch defaults to 0.022', 0.0001);
  { the system and game options (roadmap item 22) }
  CheckEquals('-1', GuiCvar('r_mode', ''), 'r_mode defaults to -1: r_customWidth x r_customHeight');
  D3ModeSize(Round(Settings.Float('r_mode', 0)), W1, H1);
  Check((W1 = 1600) and (H1 = 900), 'the default window size is 1600 x 900');
  D3ModeSize(3, W1, H1);
  Check((W1 = 640) and (H1 = 480), 'r_mode 3 is 640 x 480 (Doom 3''s r_vidModes)');
  D3ModeSize(8, W1, H1);
  Check((W1 = 1600) and (H1 = 1200), 'r_mode 8 is 1600 x 1200');
  CheckNear(1, Settings.Float('r_brightness', 0), 'r_brightness defaults to 1', 0.0001);
  Check(Settings.Bool('r_swapinterval', False), 'vertical sync on by default');
  Check(not Settings.Bool('r_skipbump', True), 'bump maps on by default');
  Check(not Settings.Bool('r_skipspecular', True), 'specular highlights on by default');
  Check(Settings.Bool('ui_showgun', False) and Settings.Bool('ui_autoreload', False) and
    Settings.Bool('ui_autoswitch', False), 'the gun, auto reload and auto switch on by default');
  CheckEquals('_forward', Settings.CommandOf('W'), 'W walks forward');
  CheckEquals('_forward', Settings.CommandOf('w'), 'key names don''t depend on the case');
  CheckEquals('_attack', Settings.CommandOf('MOUSE1'), 'the left mouse button attacks');
  CheckEquals('_impulse0', Settings.CommandOf('1'), '1 is the first weapon (impulse 0)');
  CheckEquals('_impulse13', Settings.CommandOf('R'), 'R reloads (impulse 13)');
  CheckEquals('savegame quick', Settings.CommandOf('F6'), 'F6 saves');
  CheckEquals('', Settings.CommandOf('F11'), 'F11 has no command');
  CheckEquals('W or UPARROW', Settings.KeysText('_forward'), 'the keys of a command as Doom 3 writes them');
  CheckEquals('W or UPARROW', Settings.KeysText('_FORWARD'), 'commands don''t depend on the case');
  CheckEquals('', Settings.KeysText('_zoom'), 'a command without keys');

  { key names }
  CheckEquals('UPARROW', D3KeyNameOfKey(keyArrowUp), 'the up arrow''s name');
  CheckEquals('A', D3KeyNameOfKey(keyA), 'a letter''s name');
  CheckEquals('F12', D3KeyNameOfKey(keyF12), 'F12''s name');
  CheckEquals('7', D3KeyNameOfKey(key7), 'a digit''s name');
  Check(D3KeyOfName('PGDN') = keyPageDown, 'PGDN is page down');
  Check(D3KeyOfName('f6') = keyF6, 'F6 from its name');
  Check(D3KeyOfName('z') = keyZ, 'Z from its name');
  Check(D3KeyOfName('MOUSE1') = keyNone, 'a mouse button is no key');
  Check(D3MouseOfName('MOUSE2', Button) and (Button = buttonRight), 'MOUSE2 is the right button');
  Check(not D3MouseOfName('W', Button), 'W is no mouse button');
  CheckEquals('MOUSE1', D3KeyName(InputMouseButton(TVector2.Zero, buttonLeft, 0, [])), 'a left click''s name');
  CheckEquals('MWHEELUP', D3KeyName(InputMouseWheel(TVector2.Zero, 1, True, [])), 'the wheel up''s name');
  CheckEquals('SPACE', D3KeyName(InputKey(TVector2.Zero, keySpace, ' ', [])), 'the space key''s name');

  S := TD3Settings.Create;
  try
    S.SetDefaults;
    { a key has one command: binding it again moves it }
    S.Bind('T', '_forward');
    Keys := S.KeysOf('_forward');
    CheckEquals(3, Length(Keys), 'a third key for forward');
    S.Bind('W', '_zoom');
    CheckEquals('UPARROW or T', S.KeysText('_forward'), 'W now zooms, forward keeps the others');
    CheckEquals('_zoom', S.CommandOf('W'), 'W zooms');
    S.Unbind('_back');
    CheckEquals('', S.KeysText('_back'), 'unbound: no keys');
    CheckEquals('', S.CommandOf('S'), 'S has no command after the unbind');

    { the config file: written, read into fresh settings }
    Cfg := GetTempDir(False) + 'cd3_test_settings.cfg';
    S.FileName := Cfg;
    SetGuiCvar('sensitivity', '12.5');
    SetGuiCvar('ui_name', 'Marine One');
    S.Save;
    Check(FileExists(Cfg), 'the settings file is written');
  finally
    S.Free;
  end;
  SetGuiCvar('sensitivity', '5');
  SetGuiCvar('ui_name', 'Player');
  S := TD3Settings.Create;
  try
    S.DefaultBinds;
    S.FileName := Cfg;
    S.Load;
    CheckEquals('12.5', GuiCvar('sensitivity', ''), 'the sensitivity comes back from the file');
    CheckEquals('Marine One', GuiCvar('ui_name', ''), 'a value with a space comes back');
    CheckEquals('UPARROW or T', S.KeysText('_forward'), 'the binds come back');
    CheckEquals('', S.CommandOf('S'), 'a key unbound in the file stays unbound (not the default)');
    CheckEquals('_zoom', S.CommandOf('W'), 'W zooms after the load');
    CheckEquals('savegame quick', S.CommandOf('F6'), 'a command with a space comes back');
  finally
    S.Free;
    DeleteFile(Cfg);
  end;
  SetGuiCvar('sensitivity', '5');
  SetGuiCvar('ui_name', 'Player');

  { the GUI windows }
  Gui := TD3Gui.Create;
  try
    Check(Gui.LoadFromText('windowDef Desktop { rect 0, 0, 640, 480 ' +
      'bindDef Fwd { rect 0, 0, 200, 20 bind "_forward" } ' +
      'bindDef Zoom { rect 0, 30, 200, 20 bind "_zoom" } ' +
      'editDef SaveName { rect 0, 60, 200, 20 text "gui::saveGameName" maxchars 8 } ' +
      'choiceDef Hud { rect 0, 90, 200, 20 choices "No;Yes" cvar "g_showHud" choiceType 0 } ' +
      '}'), 'a GUI with a bindDef, an editDef and a choiceDef');
    Gui.Activate(0);
    W := Gui.FindWindow('Fwd');
    Check(W <> nil, 'the bindDef exists');
    CheckEquals('W or UPARROW', Gui.PropText(W), 'a bindDef shows its command''s keys');
    CheckEquals('', Gui.PropText(Gui.FindWindow('Zoom')), 'a bindDef without keys is empty');
    Check(Gui.BindWaiting = nil, 'no bind waits at the start');
    Gui.SetCursor(50, 10);
    Gui.Click;
    Gui.ClickRelease;
    Check(Gui.BindWaiting = W, 'a clicked bindDef waits for its key');
    Check(Gui.PropText(W) <> 'W or UPARROW', 'a waiting bindDef says so');
    Gui.EndBindWait;
    Check(Gui.BindWaiting = nil, 'the wait ends');

    { an editDef whose text is a GUI state key edits it }
    Gui.SetState('saveGameName', 'ab');
    W := Gui.FindWindow('SaveName');
    Gui.SetCursor(50, 70);
    Gui.Click;
    Gui.ClickRelease;
    Check(Gui.Focus = W, 'the clicked editDef has the focus');
    Gui.KeyDown(0, 'c');
    CheckEquals('abc', Gui.StateValue('saveGameName'), 'typing goes to the GUI state');
    Gui.KeyDown(8, #0);
    Gui.KeyDown(8, #0);
    CheckEquals('a', Gui.StateValue('saveGameName'), 'backspace too');
    Gui.SetState('saveGameName', 'slot');
    Gui.KeyDown(27, #0);
    CheckEquals('slot', Gui.PropText(W), 'the editDef shows the state the game set');

    { a choice reads its cvar again (the options pages'' "resetCvars") }
    W := Gui.FindWindow('Hud');
    CheckEquals('Yes', Gui.PropText(W), 'the choice shows the cvar');
    GuiCvars.Values['g_showhud'] := '0';
    CheckEquals('Yes', Gui.PropText(W), 'a cvar changed behind the GUI doesn''t show yet');
    Gui.ReadCvars;
    CheckEquals('No', Gui.PropText(W), 'ReadCvars shows it');
    Gui.SetCursor(50, 100);
    Gui.Click;
    Gui.ClickRelease;
    CheckEquals('1', GuiCvar('g_showhud', ''), 'a click on the choice writes the cvar');
  finally
    Gui.Free;
  end;
end;
