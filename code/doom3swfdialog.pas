{
  Copyright 2026 Castle Doom 3 developers.

  This program is free software; you can redistribute it and/or modify it
  under the terms of the GNU General Public License as published by the Free
  Software Foundation; either version 2 of the License, or (at your option)
  any later version.

  Doom 3 BFG's dialogs: the Flash movie generated/swf/dialog.bswf, shown
  over the menus like idCommonDialog (neo/framework/Common_dialog.cpp) with
  the movie's own ActionScript done here (this port's ActionScript doesn't
  run the functions a movie defines): the message is pushed down to the
  bottom of its five lines, "base" rolls on and stops at the frame of the
  message's line count, then showMessage rolls the title and the message
  on, the button bar follows (updatePrompts: the options from the left, the
  selected one lit; updateCmds: they take the mouse and keys).

  Show gives the title, the message (#str ids or text) and up to four
  options; choosing one sends its action to OnAction and closes the
  dialog. Left / Right move the selection, Enter chooses, Escape chooses
  the cancel option (when there is one).
}
unit Doom3SwfDialog;

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes,
  CastleKeysMouse,
  Doom3Swf;

type
  TSwfDialogActionEvent = procedure(const Action: String) of object;

  TD3SwfDialog = class
  strict private
    const
      MaxOptions = 4;
    var
      FMovie: TD3Swf;
      FActive, FReady, FMessageShown: Boolean;
      FTitle, FMessage: String;
      FTexts, FActions: array of String;
      FCancel, FSel, FLines: Integer;
      FHover, FPress: Integer;
      FOnAction: TSwfDialogActionEvent;
      { the mouse targets' tags (owned): btn0..4, btnLeft, btnRight }
      FTargets: array [0..MaxOptions + 2] of TObject;
    procedure Ignore(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure LocalString(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure OneLine(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure ShowMessageNative(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure UpdatePromptsNative(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure UpdateCmdsNative(const Movie: TD3Swf; const Args: TSwfValueArray);
    procedure BaseFrame(const Sprite: TSwfSpriteInstance);
    procedure ShowMessage;
    procedure UpdatePrompts;
    procedure Choose(const Index: Integer);
    procedure Step(const Dir: Integer);
  public
    constructor Create;
    destructor Destroy; override;
    { dialog.bswf of the data; False when it hasn't it }
    function Load: Boolean;
    { idCommonDialog::ShowDialog: Texts and Actions of the options (the
      first selected), Cancel: the option Escape chooses (-1 none) }
    procedure Show(const Title, Message: String; const Texts, Actions: array of String;
      const Cancel: Integer = -1);
    { gone without choosing }
    procedure Close;
    procedure Update(const Seconds: Single);
    { the movie added to List (over what is there) }
    procedure RecordDraws(const Width, Height: Integer; const List: TSwfDrawList);
    { the mouse at X, Y (pixels from the top left of a Width x Height
      screen); Down: the left button }
    procedure Mouse(const X, Y: Single; const Width, Height: Integer; const Down: Boolean);
    { a key: True when the dialog used it (while shown, all of them) }
    function Key(const K: TKey): Boolean;
    { choose option Index now (demo scripts) }
    procedure Select(const Index: Integer);
    property Active: Boolean read FActive;
    { the buttons take input (updateCmds ran) }
    property Ready: Boolean read FReady;
    property Movie: TD3Swf read FMovie;
    property OnAction: TSwfDialogActionEvent read FOnAction write FOnAction;
    function Describe: String;
  end;

implementation

uses
  Math, CastleLog, CastleUtils, CastleVectors,
  Doom3Decls;

const
  { the message field's lines: shorter messages start lower }
  MessageLines = 6;
  { the mouse targets' tags: an option or the arrows }
  TagLeft = 100;
  TagRight = 101;

type
  TDialogTarget = class
    Code: Integer;
  end;

constructor TD3SwfDialog.Create;
var
  I: Integer;
begin
  inherited Create;
  FMovie := TD3Swf.Create;
  FCancel := -1;
  FHover := -1;
  FPress := -1;
  for I := 0 to High(FTargets) do
  begin
    FTargets[I] := TDialogTarget.Create;
    if I <= MaxOptions then
      TDialogTarget(FTargets[I]).Code := I
    else
    if I = MaxOptions + 1 then
      TDialogTarget(FTargets[I]).Code := TagLeft
    else
      TDialogTarget(FTargets[I]).Code := TagRight;
  end;
end;

destructor TD3SwfDialog.Destroy;
var
  I: Integer;
begin
  FreeAndNil(FMovie);
  for I := 0 to High(FTargets) do
    FreeAndNil(FTargets[I]);
  inherited;
end;

procedure TD3SwfDialog.Ignore(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
end;

procedure TD3SwfDialog.LocalString(const Movie: TD3Swf; const Args: TSwfValueArray);
var
  V: TSwfValue;
begin
  V.Kind := svString;
  V.Num := 0;
  V.Obj := nil;
  V.Str := '';
  if (Length(Args) > 0) and (Args[0].Kind = svString) then
    V.Str := D3LangString(Args[0].Str);
  Movie.NativeResult := V;
end;

procedure TD3SwfDialog.OneLine(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  Movie.NativeResult := SwfValNum(1);
end;

function TD3SwfDialog.Load: Boolean;
const
  Natives: array [0..4] of String = ('inhibitControl', 'useInhibit', 'playSound', 'stopSounds',
    'swapPS3Buttons');
var
  N: String;
begin
  for N in Natives do
    FMovie.SetNative(N, @Ignore);
  FMovie.SetNative('getLocalString', @LocalString);
  FMovie.SetNative('calcNumLines', @OneLine);
  { the movie's own functions, called by its frames }
  FMovie.SetNative('showMessage', @ShowMessageNative);
  FMovie.SetNative('updatePrompts', @UpdatePromptsNative);
  FMovie.SetNative('updateCmds', @UpdateCmdsNative);
  Result := FMovie.Load('generated/swf/dialog.bswf');
end;

procedure TD3SwfDialog.Show(const Title, Message: String; const Texts, Actions: array of String;
  const Cancel: Integer);
var
  I: Integer;
  Info, TitleText: TSwfTextInstance;
  Base, Btn: TSwfSpriteInstance;
begin
  FTitle := Title;
  FMessage := Message;
  SetLength(FTexts, Min(Length(Texts), MaxOptions));
  SetLength(FActions, Length(FTexts));
  for I := 0 to High(FTexts) do
  begin
    FTexts[I] := Texts[I];
    if I <= High(Actions) then
      FActions[I] := Actions[I]
    else
      FActions[I] := '';
  end;
  FCancel := Cancel;
  FSel := 0;
  FHover := -1;
  FPress := -1;
  FReady := False;
  FMessageShown := False;
  FActive := True;
  { idSWF::Activate: the movie from its start (its first frame's script
    runs; what it can't do is done below) }
  FMovie.Restart;
  Info := FMovie.NestedText(['dialog', 'info', 'txtInfo']);
  FLines := 1;
  if Info <> nil then
  begin
    Info.SetStrokeInfo(True, 0.75, 1.75);
    Info.SetText(D3LangString(Message));
    FLines := Max(1, Info.LineCount);
    { pushed down to the field's last lines }
    Info.SetText(StringOfChar(#10, Max(0, MessageLines - FLines)) + D3LangString(Message));
  end;
  TitleText := FMovie.NestedText(['base', 'dialogTitle', 'titleInfo', 'txtTitle']);
  if TitleText <> nil then
    TitleText.SetText(UpperCase(D3LangString(Title)));
  if FMovie.Nested(['base', 'dialogTitle']) <> nil then
    FMovie.Nested(['base', 'dialogTitle']).SetAlpha(0);
  for I := 0 to MaxOptions do
  begin
    Btn := FMovie.Nested(['buttonBar', 'btn' + IntToStr(I)]);
    if Btn = nil then
      Continue;
    Btn.SetVisible(False);
    Btn.Tag := FTargets[I];
    Btn.MouseTarget := True;
  end;
  for I := 0 to 1 do
  begin
    Btn := FMovie.Nested([Iff(I = 0, 'btnLeft', 'btnRight')]);
    if Btn = nil then
      Continue;
    Btn.Tag := FTargets[MaxOptions + 1 + I];
    Btn.MouseTarget := True;
    Btn.SetVisible(Length(FTexts) > 1);
  end;
  Base := FMovie.Nested(['base']);
  if Base <> nil then
  begin
    Base.OnEnterFrame := @BaseFrame;
    Base.PlayFrame('rollOn');
  end;
  WritelnLog('Doom3SwfDialog', 'Dialog "%s": "%s" (%d lines), %d options',
    [D3LangString(Title), StringReplace(D3LangString(Message), #10, ' ', [rfReplaceAll]),
     FLines, Length(FTexts)]);
end;

procedure TD3SwfDialog.BaseFrame(const Sprite: TSwfSpriteInstance);
begin
  { base's frames 5, 8, 11, 14, 17: stop there for a message of 1..5
    lines and show it }
  if FMessageShown or (Sprite.CurrentFrame < 2 + 3 * EnsureRange(FLines, 1, 5)) then
    Exit;
  Sprite.Stop;
  ShowMessage;
end;

procedure TD3SwfDialog.ShowMessageNative(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  ShowMessage;
end;

procedure TD3SwfDialog.ShowMessage;
var
  Title, Bar, Sp: TSwfSpriteInstance;
  T: TSwfTextInstance;
  E: TSwfDisplay;
begin
  if FMessageShown then
    Exit;
  FMessageShown := True;
  Sp := FMovie.Nested(['dialog']);
  if Sp <> nil then
    Sp.PlayFrame('rollOn');
  Title := FMovie.Nested(['base', 'dialogTitle']);
  Bar := FMovie.Nested(['base', 'bar']);
  if Title <> nil then
  begin
    Title.SetAlpha(0.75);
    if (Bar <> nil) and (Bar.Entry <> nil) then
    begin
      E := Bar.Entry;
      Title.SetYPos(E.Matrix.TY + 10);
    end;
  end;
  T := FMovie.NestedText(['base', 'dialogTitle', 'titleInfo', 'txtTitle']);
  if T <> nil then
    T.SetStrokeInfo(True, 1, 2);
  Sp := FMovie.Nested(['base', 'bar', 'barEffects']);
  if Sp <> nil then
    Sp.PlayFrame('rollOn');
end;

procedure TD3SwfDialog.UpdatePromptsNative(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  UpdatePrompts;
end;

procedure TD3SwfDialog.UpdateCmdsNative(const Movie: TD3Swf; const Args: TSwfValueArray);
begin
  { the buttons work from now }
  FReady := True;
  UpdatePrompts;
end;

procedure TD3SwfDialog.UpdatePrompts;
var
  I: Integer;
  X: Single;
  Btn, Sel, NonSel: TSwfSpriteInstance;
  Prompt, BtnText: TSwfTextInstance;
begin
  { the dialog's updatePrompts on PC: the options from the left, 75 apart }
  X := 0;
  for I := 0 to MaxOptions do
  begin
    Btn := FMovie.Nested(['buttonBar', 'btn' + IntToStr(I)]);
    if Btn = nil then
      Continue;
    if I > High(FTexts) then
    begin
      Btn.SetVisible(False);
      Continue;
    end;
    Btn.SetVisible(True);
    BtnText := Btn.ChildText('txtBtn');
    if BtnText <> nil then
      BtnText.SetText('');
    Prompt := Btn.ChildText('txtPrompt');
    Sel := Btn.ChildSprite('sel');
    NonSel := Btn.ChildSprite('nonSel');
    if Prompt <> nil then
    begin
      Prompt.SetText(D3LangString(FTexts[I]));
      Prompt.SetStrokeInfo(True, 0.75, 1.75);
      if I = FSel then
        Prompt.Color := Vector4(1, 1, 1, 1)
      else
        Prompt.Color := Vector4(1, 1, 1, 0.55);
    end;
    if Sel <> nil then
      Sel.SetVisible(I = FSel);
    if NonSel <> nil then
      NonSel.SetVisible((I <> FSel) and (I < 4));
    Btn.SetXPos(X);
    if Prompt <> nil then
      X := X + Prompt.TextLength + 75;
  end;
end;

procedure TD3SwfDialog.Close;
begin
  if not FActive then
    Exit;
  FActive := False;
  FReady := False;
  WritelnLog('Doom3SwfDialog', 'Dialog closed');
end;

procedure TD3SwfDialog.Choose(const Index: Integer);
var
  A: String;
begin
  if (Index < 0) or (Index > High(FTexts)) then
    Exit;
  A := FActions[Index];
  WritelnLog('Doom3SwfDialog', 'Dialog option %d (%s): "%s"', [Index, D3LangString(FTexts[Index]), A]);
  Close;
  if (A <> '') and Assigned(FOnAction) then
    FOnAction(A);
end;

procedure TD3SwfDialog.Select(const Index: Integer);
begin
  if FActive then
    Choose(Index);
end;

procedure TD3SwfDialog.Step(const Dir: Integer);
begin
  if Length(FTexts) < 2 then
    Exit;
  FSel := (FSel + Dir + Length(FTexts)) mod Length(FTexts);
  UpdatePrompts;
end;

procedure TD3SwfDialog.Update(const Seconds: Single);
begin
  if FActive then
    FMovie.Update(Seconds);
end;

procedure TD3SwfDialog.RecordDraws(const Width, Height: Integer; const List: TSwfDrawList);
begin
  if FActive then
    FMovie.RecordDraws(Width, Height, List, True);
end;

procedure TD3SwfDialog.Mouse(const X, Y: Single; const Width, Height: Integer; const Down: Boolean);
var
  Hit: TSwfSpriteInstance;
  Code: Integer;
begin
  if not (FActive and FReady) then
    Exit;
  Hit := FMovie.HitTest(X, Y, Width, Height);
  Code := -1;
  if (Hit <> nil) and (Hit.Tag is TDialogTarget) then
    Code := TDialogTarget(Hit.Tag).Code;
  { onRollOver: the option under the mouse is selected (the selected
    option's highlight shape reaches over the next option's left part and
    is drawn above it, so there it stays selected, as in idSWF::HitTest) }
  if (Code <> FHover) and (Code >= 0) and (Code <= High(FTexts)) and (Code <> FSel) then
  begin
    FSel := Code;
    UpdatePrompts;
  end;
  FHover := Code;
  { onPress on the selected one, the arrows }
  if Down and (FPress < 0) then
    FPress := Code + 1000
  else
  if not Down and (FPress >= 0) then
  begin
    if (FPress - 1000 = Code) and (Code >= 0) then
      case Code of
        TagLeft: Step(-1);
        TagRight: Step(1);
        else Choose(Code);
      end;
    FPress := -1;
  end;
end;

function TD3SwfDialog.Key(const K: TKey): Boolean;
begin
  Result := FActive;
  if not (FActive and FReady) then
    Exit;
  case K of
    keyArrowLeft: Step(-1);
    keyArrowRight: Step(1);
    keyEnter, keySpace: Choose(FSel);
    keyEscape: Choose(FCancel);
  end;
end;

function TD3SwfDialog.Describe: String;
begin
  if not FActive then
    Exit('no dialog');
  Result := Format('dialog "%s", %d options, selected %d (%s)%s',
    [D3LangString(FTitle), Length(FTexts), FSel,
     Iff((FSel >= 0) and (FSel <= High(FTexts)), D3LangString(FTexts[Min(FSel, High(FTexts))]), ''),
     Iff(FReady, '', ', rolling on')]);
end;

end.
