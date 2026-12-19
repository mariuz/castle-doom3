#!/bin/bash
# CI's autotests (.github/workflows/build.yml, job autotest): each run_test
# plays a demo script in the game, then its checks grep the game's log.
# A test's checks follow its run_test line and read only its own log, so
# the list can be split: CI runs a shard per job,
#   python3 tools/ci_local.py --shard 2/3 --emit > shard.sh && bash shard.sh
# On Windows, python tools/ci_local.py [names] runs them here.
set -eu
mkdir -p test_output
run_test() {
  # $4: environment settings for this run ("CD3_X=0 CD3_Y=1")
  name="$1"; map="$2"; demo="$3"; runenv="${4:-}"
  echo "::group::autotest $name"
  status=0
  env $runenv timeout 600 xvfb-run -a -s "-screen 0 1600x900x24" ./castle-doom3 --autotest "$map" "test_output/$name" --demo "$demo" > "test_output/$name.log" 2>&1 || status=$?
  tail -n 40 "test_output/$name.log"
  echo "::endgroup::"
  if [ "$status" -ne 0 ]; then
    echo "::error::autotest $name exited with $status"; exit 1
  fi
  if grep -q "shader not compiled\|not linked:" "test_output/$name.log"; then
    echo "::error::GLSL shader compile or link error in autotest $name"; exit 1
  fi
  # a demo with a screenshot step (S) must leave its PNG
  if echo ",$demo," | grep -q ",S,"; then
    ls test_output/"$name"_*.png >/dev/null 2>&1 || { echo "::error::autotest $name took no screenshot"; exit 1; }
  fi
  if grep -q "Exception" "test_output/$name.log"; then
    echo "::error::Exception in autotest $name"; exit 1
  fi
}
run_test start testmap "W:2,S,T:-45,S,Q"
# Resurrection of Evil's bloom (FullscreenFX_Bloom, toggleBloom): 30 scaled copies of the frame added over it
run_test bloom testmap "W:1,O:notarget,S,O:bloom 1 -0.015,W:1,S,O:bloom 0,W:0.3,S,Q"
grep -q "Bloom on (intensity -0.015" test_output/bloom.log || { echo "::error::the bloom console command should switch the bloom on"; exit 1; }
"$(command -v python3 || command -v python)" -c "
from PIL import Image, ImageStat
a, b = [ImageStat.Stat(Image.open('test_output/bloom_%d.png' % i).convert('L')).mean[0] for i in (1, 2)]
assert b > a * 1.3, 'the bloom should brighten the view (%.1f -> %.1f)' % (a, b)
" || { echo "::error::the bloom should brighten the view"; exit 1; }
# sys.trace names what it hits and passes its pass entity; trigger_touch calls its function with what is in it (alphalabs3's crane)
run_test trace testmap "W:1,O:call test_trace,O:activate trigger_touch_1,W:1,Q"
grep -q "Script: trace hits crate_1" test_output/trace.log || { echo "::error::sys.trace should hit crate_1 (getTraceEntity)"; exit 1; }
grep -q "Script: trace past crate_1 hits the world" test_output/trace.log || { echo "::error::sys.trace should pass through its pass entity crate_1 to the floor"; exit 1; }
grep -q "Script: touched by moveable_barrel_1" test_output/trace.log || { echo "::error::trigger_touch_1 should call test_touched with moveable_barrel_1"; exit 1; }
run_test ladder testmap "W:1,O:god,O:notarget,G:620 176 0,A:0,W:1,GO:1 0 5 max=150,W:1,S,GO:-1 0 5 max=150,W:1,S,Q"
grep -q "Ladder: Player on a ladder at" test_output/ladder.log || { echo "::error::the player should get on the ladder up the balcony's west face (textures/common/ladder)"; exit 1; }
grep -q "Ladder: Player off the ladder's top" test_output/ladder.log || { echo "::error::the climb should end over the ladder's top"; exit 1; }
grep -qE "ladder_1.png.*eye [0-9.]+ 17[56][.0-9]* 16[34]" test_output/ladder.log || { echo "::error::after climbing the ladder the eye should be on the balcony (z 164)"; exit 1; }
grep -qE "ladder_2.png.*eye [0-9.]+ 17[56][.0-9]* (68|67\.9)" test_output/ladder.log || { echo "::error::backing down the ladder should end on room B's floor (eye z 68)"; exit 1; }
if grep -q "Fall of" test_output/ladder.log; then echo "::error::climbing down a ladder is not a fall"; exit 1; fi
run_test ladder_strafe testmap "W:1,O:god,O:notarget,G:690 168 0,A:0,W:1,GO:1 0 0.4,W:0.5,GO:0 1 2 max=8,W:0.5,O:pos,S,Q"
grep -qE "Position: origin 695[.0-9]* 1(4[4-9]|5[0-9]|60)[.0-9]* [2-9][0-9]" test_output/ladder_strafe.log || { echo "::error::strafing right on the ladder should move along it at the same height"; exit 1; }
run_test spin testmap "W:1,O:god,O:notarget,O:push moveable_barrel_1 0 0 300 0 3 0,W:4,O:push moveable_barrel_1 0 0 0,W:0.1,Q"
grep -q "moveable_barrel_1 tips over: at rest with its -x axis up" test_output/spin.log || { echo "::error::a barrel tossed up with a spin of 3 should land on its side (-x axis up)"; exit 1; }
run_test avoid testmap "W:1,O:god,O:notarget,O:setorigin moveable_barrel_1 510 200 0,W:1,G:420 -250 0,O:activate blob_dodger_1,W:8,Q"
grep -q "blob_dodger_1 steers around moveable_barrel_1" test_output/avoid.log || { echo "::error::blob_dodger_1 should steer around the barrel put in its way"; exit 1; }
grep -q "Script: blob_dodger_1 at its combat node" test_output/avoid.log || { echo "::error::blob_dodger_1 should still reach its combat node past the barrel"; exit 1; }
run_test gamma testmap "W:1,O:r_gamma 2,W:0.5,S,O:r_gamma 1,W:0.3,Q"
grep -q "GameDisplay: Gamma 2: a shader over a copy of the frame" test_output/gamma.log || { echo "::error::r_gamma 2 should draw the gamma pass"; exit 1; }
! grep -q "Gamma shader failed" test_output/gamma.log || { echo "::error::the gamma shader failed"; exit 1; }
run_test autosave testmap "W:1,O:endlevel,W:6,Q"
[ "$(grep -c 'Game saved: .*autosave__' test_output/autosave.log)" = "1" ] || { echo "::error::only the level reached by the level's end should autosave (not the map started directly)"; exit 1; }
grep -q "Game saved: .*autosave__test_level.sav" test_output/autosave.log || { echo "::error::the autosave should be named after the mapDef's name (AutoSave: Test Level)"; exit 1; }
run_test door testmap "W:1,G:200 0 0,A:0,W:2.2,S,G:420 -250 0,A:20,F,W:0.4,S,Q"
run_test fight testmap "W:1,O:notarget,G:400 -100 0,N:0,W:0.3,Y,X,W:0.4,X,W:0.4,X,W:0.4,X,W:0.4,X,W:0.4,X,W:0.4,X,W:0.4,X,W:0.4,S,W:3,S,Q"
grep -q 'Ragdoll of blob_1: articulated figure "test_blob": 6 bodies, 5 constraints' test_output/fight.log || { echo "::error::the killed blob should fall as its articulated figure (af/test_creatures.af)"; exit 1; }
grep -q "Ragdoll of blob_1 settled" test_output/fight.log || { echo "::error::the blob's ragdoll should settle"; exit 1; }
grep -q "Killed blob_1" test_output/fight.log || { echo "::error::the creature was not killed"; exit 1; }
run_test menu MENU "W:1,S,C:320 300,W:0.5,S,Q"
grep -q 'Menu GUI "guis/mainmenu.gui" (6 windows)' test_output/menu.log || { echo "::error::the title menu GUI (with its #include, past the stray */) should load"; exit 1; }
grep -q 'Menu GUI: "maplist"' test_output/menu.log || { echo "::error::MAP LIST should switch to the map list"; exit 1; }
run_test menunew MENU "W:1,C:320 240,W:0.5,Q"
grep -q 'Start map "testmap"' test_output/menunew.log || { echo "::error::NEW GAME should start the test map"; exit 1; }
run_test datamenu MENU "W:1,D:open,W:0.5,S,D:download,W:0.3,S,D:cancel,W:0.3,Q"
grep -q 'Doom 3 installs found' test_output/datamenu.log || { echo "::error::the data panel should list the Doom 3 installs found"; exit 1; }
grep -q 'Data: asking before the demo download' test_output/datamenu.log || { echo "::error::the demo download should ask first"; exit 1; }
run_test classic MENU "W:1,D:classic 1,W:0.3,S,C:320 240,W:1,Q"
grep -q 'GameViewMenu: Classic mode on' test_output/classic.log || { echo "::error::D:classic 1 should turn classic mode on"; exit 1; }
run_test classicgame testmap "W:1,O:classic 1,W:2,S,Q"
grep -q 'Classic mode on: Doom 3 2004 look' test_output/classicgame.log || { echo "::error::console classic 1 should turn classic mode on"; exit 1; }
grep -q 'Look: Doom 3 2004 (lights x1, g_fov 90' test_output/classicgame.log || { echo "::error::the test level should have the 2004 look (lights x1, g_fov 90)"; exit 1; }
run_test ingamemenu testmap "W:1,O:menu,W:0.5,S,O:menu esc,W:0.5,S,Q"
grep -q 'Menu GUI "guis/mainmenu.gui" (6 windows, in game)' test_output/ingamemenu.log || { echo "::error::console menu should open the menu over the game"; exit 1; }
grep -q 'Menu GUI: "close"' test_output/ingamemenu.log || { echo "::error::escape in the menu should close it"; exit 1; }
run_test static testmap "W:1,G:740 -200 96,A:-45,W:0.5,S,G:-60 100 0,A:90,W:0.3,GO:1 0 1.5,S,Q"
grep -q "23 static models" test_output/static.log || { echo "::error::static models (LWO / ASE) not loaded"; exit 1; }
run_test clip testmap "W:1,G:-200 -100 0,A:90,W:0.3,GO:1 0 1.5,S,Q"
grep -Eq "testmap.cm.: [0-9]+ models" test_output/clip.log || { echo "::error::collision model not loaded"; exit 1; }
run_test portals testmap "W:1,S,G:200 0 0,A:0,W:2.2,S,A:180,W:0.2,S,Q"
grep "Screenshot" test_output/portals.log | sed -n 1p | grep -q "visible areas 1" || { echo "::error::closed door should hide room B"; exit 1; }
grep "Screenshot" test_output/portals.log | sed -n 2p | grep -q "visible areas 2" || { echo "::error::room B should be visible through the open door"; exit 1; }
grep "Screenshot" test_output/portals.log | sed -n 3p | grep -q "visible areas 1" || { echo "::error::room B should be hidden behind the camera"; exit 1; }
run_test gibs testmap "W:1,O:notarget,G:560 -100 0,A:60,W:0.5,O:hurtmonster blob_1 damage_test_hurt 10,W:0.15,S,W:0.6,O:hurtmonster blob_1 damage_test_gib,W:0.2,S,W:0.5,S,W:0.6,S,G:640 -260 0,W:0.6,O:god,W:0.5,Q"
grep -q "blob_1 sound snd_pain_medium" test_output/gibs.log || { echo "::error::a hurt monster should cry (snd_pain_medium)"; exit 1; }
grep -q "Gibbed blob_1 (damage_test_gib): 3 gibs" test_output/gibs.log || { echo "::error::a gibbing damage def should gib the monster"; exit 1; }
grep -q "Gib lands at" test_output/gibs.log || { echo "::error::the gibs should land"; exit 1; }
grep -q "Player sound snd_pain_small" test_output/gibs.log || { echo "::error::trigger_hurt_1 should hurt the player"; exit 1; }
run_test particles testmap "W:1,A:90,W:1,S,A:45,X,W:0.15,S,O:particles,G:420 -250 0,A:90,O:activate fx_test_1,W:0.15,S,O:activate emitter_ring_1,A:-20,W:0.5,S,O:particles,Q"
grep -q "Particles: 2 emitter entities (1 on), 1 fx entities" test_output/particles.log || { echo "::error::particle emitter entities not spawned"; exit 1; }
grep -q "emitter_steam_1: test_steam (2 stages, [1-9][0-9]* particles)" test_output/particles.log || { echo "::error::the steam vent has no live particles"; exit 1; }
grep -q "First weapon_test_pistol smoke_muzzle: test_muzzle" test_output/particles.log || { echo "::error::no muzzle smoke after a shot"; exit 1; }
grep -q "FX fx/test_blast started" test_output/particles.log || { echo "::error::func_fx activation did not start its fx"; exit 1; }
grep -q "Emitter emitter_ring_1 on" test_output/particles.log || { echo "::error::activating func_emitter did not switch it on"; exit 1; }
run_test exactstages testmap "W:1,O:notarget,G:40 -100 0,A:-30,P:15,W:0.5,S,G:340 100 0,A:90,P:-70,W:0.5,S,G:400 250 0,A:180,W:0.5,S,G:420 -250 0,A:0,X,W:0.4,S,G:420 -250 0,A:90,O:activate fx_test_1,W:0.3,G:400 -150 0,A:90,P:-35,W:0.2,S,Q"
grep -q 'Conditional stages: 1 shapes with an "if" condition' test_output/exactstages.log || { echo "::error::the crate_2 glow stage should be conditional (if parm7)"; exit 1; }
grep -q "Special stages: 2 heat haze" test_output/exactstages.log || { echo "::error::the lit heat haze wall should add a haze overlay"; exit 1; }
grep -q "Decal textures/test/decal_hole at 480 -250 68\.25 (size 8" test_output/exactstages.log || { echo "::error::the bullet should leave a decal on the pillar"; exit 1; }
grep -q "Decal textures/test/decal_hole at 400 -60 0 (size 32" test_output/exactstages.log || { echo "::error::the FX decal action should leave a decal on the floor"; exit 1; }
# mirrors, deforms (tube, expand, move, eyeball), bumpy reflections, vertex colors, decals projected onto entities
run_test deforms testmap "W:1,O:notarget,G:400 100 0,A:0,W:0.5,S,G:-150 90 0,A:180,W:0.5,S,G:40 120 0,A:30,W:0.5,S,W:1,S,G:60 150 0,A:90,W:0.3,S,G:-150 185 0,A:180,W:0.3,S,G:-60 60 0,A:135,W:0.3,S,G:60 -160 0,A:0,W:0.3,O:decal textures/test/decal_hole 16,W:0.3,S,Q"
grep -q "Special stages: 2 heat haze glass surfaces, 2 reflections, 1 mirrors" test_output/deforms.log || { echo "::error::the mirrorRenderMap stage should make a mirror"; exit 1; }
grep -q "Deforms: 1 tube shapes, 1 eyeball surfaces" test_output/deforms.log || { echo "::error::the beam (deform tube) and the wall eye (deform eyeball) should be built"; exit 1; }
cmp -s test_output/deforms_3.png test_output/deforms_4.png && { echo "::error::the expanding box (deform expand) should pulse"; exit 1; } || true
grep -Eq "Decal textures/test/decal_hole at .* \(size 16, [12] decals, [0-9]+ triangles, [12] entity scenes\)" test_output/deforms.log || { echo "::error::the console decal should be projected onto crate_1 (and crate_2 beside it)"; exit 1; }
# characters block the player's box (CONTENTS_BODY): test_walker_1, 32 wide, stands at x -200
run_test bodies testmap "W:1,O:notarget,G:-100 60 0,A:180,W:0.3,GO:1 0 2,O:pos,Q"
grep -qE "Position: origin -167\.[78] 60\.0 " test_output/bodies.log || { echo "::error::test_walker_1 should stop the player"; exit 1; }
run_test guiscripts testmap "W:1,O:notarget,G:-190 -60 0,A:180,P:12,W:1,S,O:guis,X,W:0.3,S,W:1,S,A:0,W:0.5,O:guis,Q"
grep -q "GUI focus: guis/test_panel.gui (panel_1)" test_output/guiscripts.log || { echo "::error::looking at the panel should focus its GUI"; exit 1; }
grep -q "GUI guis/test_panel.gui (panel_1): click at 320 43" test_output/guiscripts.log || { echo "::error::the attack button should click the GUI at the cursor"; exit 1; }
grep -q "Light light_panel_1 on" test_output/guiscripts.log || { echo "::error::the GUI's activate command should switch the panel's light on"; exit 1; }
grep -q "Script: GUI clicked" test_output/guiscripts.log || { echo "::error::the GUI's runScript command should run the map script function"; exit 1; }
grep -q 'Font "fonts/test": 3 sizes' test_output/guiscripts.log || { echo "::error::the Doom 3 font should load"; exit 1; }
run_test playerinfo testmap "W:1,O:notarget,O:activate target_tip_1,O:activate item_objective_1,O:activate func_radiochatter_1,W:0.5,S,O:pda,W:0.3,S,O:pda,O:activate target_setshaderparm_1,O:activate target_fadeentity_1,G:40 -100 0,A:-30,P:15,W:1.2,S,O:give weapon_test_grenade,O:give ammo_test_grenades 3,O:weapon 3,W:1.5,S,X,W:0.3,S,O:objectives,Q"
grep -q "Tip: TIP: Press E to use panels and doors" test_output/playerinfo.log || { echo "::error::target_tip should show a tip"; exit 1; }
grep -q "New objective: Find the keycard" test_output/playerinfo.log || { echo "::error::item_objective should give an objective"; exit 1; }
grep -q "Radio chatter func_radiochatter_1" test_output/playerinfo.log || { echo "::error::func_radiochatter should play"; exit 1; }
grep -q 'HUD GUI "guis/test_hud.gui"' test_output/playerinfo.log || { echo "::error::the test level should show its HUD GUI (player_test's hud key)"; exit 1; }
grep -q "PDA screen open" test_output/playerinfo.log || { echo "::error::the pda command should open the PDA screen"; exit 1; }
grep -q "crate_2 shaderParm7 = 0" test_output/playerinfo.log || { echo "::error::target_setshaderparm should set the parm"; exit 1; }
grep -q "Weapon weapon_test_grenade holds projectile_test_grenade" test_output/playerinfo.log || { echo "::error::createProjectile should hold the grenade"; exit 1; }
grep -q "Weapon weapon_test_grenade launches its held projectile_test_grenade" test_output/playerinfo.log || { echo "::error::launchProjectiles should throw the held grenade"; exit 1; }
run_test shadows testmap "W:1,O:notarget,G:250 -40 0,A:-125,W:0.4,S,O:r_shadows 0,W:0.2,S,Q"
grep "Screenshot" test_output/shadows.log | sed -n 1p | grep -q "shadows light_1" || { echo "::error::light_1 should cast the shadows"; exit 1; }
grep "Screenshot" test_output/shadows.log | sed -n 2p | grep -q "shadows none" || { echo "::error::r_shadows 0 should turn shadows off"; exit 1; }
# several lights casting shadow volumes (CGE change A, TCastleViewport.ShadowVolumesMaxLights); the default is eight (one until 2026-12-09, four until 2026-12-13; roadmap item 2)
grep -q "Shadow casters: 20 brushes" test_output/shadows.log || { echo "::error::the .cm brushes should cast shadows"; exit 1; }
grep -q 'Prelight shadow volume "_prelight_light_1": 20 triangles' test_output/shadows.log || { echo "::error::the precomputed shadow volume of light_1 should cast"; exit 1; }
# (at the open door: shut, it keeps the lights of the room behind it out)
run_test shadowlights testmap "W:1,O:notarget,G:200 0 0,A:0,W:2.5,S,G:-160 -160 0,A:45,O:r_shadowLights 3,W:0.4,S,O:r_useDepthBounds 0,W:0.2,S,O:r_useDepthBounds 1,O:r_shadowLights 1,W:0.2,S,Q"
grep "Screenshot" test_output/shadowlights.log | sed -n 1p | grep -qE "shadows( [a-z_0-9]+){4,}\)" || { echo "::error::by default four or more lights should cast shadows (r_shadowLights 8)"; exit 1; }
grep "Screenshot" test_output/shadowlights.log | sed -n 2p | grep -qE "shadows light_1 [a-z_0-9]+ [a-z_0-9]+\)" || { echo "::error::r_shadowLights 3 should make three lights cast shadows"; exit 1; }
grep "Screenshot" test_output/shadowlights.log | sed -n 4p | grep -qE "shadows light_1\)" || { echo "::error::r_shadowLights 1 should leave one shadow light"; exit 1; }
# the precomputed shadow volumes cast with several lights, each for its light (CGE change S); the depth bounds test per light is switchable
grep -qE "Shadow lights: light_1 [a-z_0-9]+ [a-z_0-9]+ \(1 precomputed volumes, each for its light\)" test_output/shadowlights.log || { echo "::error::light_1's precomputed shadow volume should cast with three shadow lights"; exit 1; }
grep -q "Depth bounds per shadow light off" test_output/shadowlights.log || { echo "::error::r_useDepthBounds 0 should be logged"; exit 1; }
# the debug views of lights and physics (Doom3DebugDraw: r_showLights, g_showTriggers, g_showCollisionWorld, g_showCollisionModels)
run_test debugdraw testmap "W:1,O:notarget,G:-160 -160 0,A:45,O:r_showLights 2,O:g_showTriggers 1,O:g_showCollisionWorld 1,O:g_showCollisionModels 1,W:0.3,S,O:r_debugLinesFront 1,W:0.2,S,Q"
grep -qE "Debug view: lights [0-9]+, triggers 8, collision polygons [1-9][0-9]*, bodies [1-9][0-9]*, segments [1-9]" test_output/debugdraw.log || { echo "::error::the debug views should draw lights, the 8 trigger volumes, collision polygons and bodies"; exit 1; }
run_test stages testmap "W:1,O:notarget,G:640 -150 0,A:90,P:45,W:0.4,S,G:740 -200 96,A:-45,W:0.3,S,W:1,S,Q"
grep -q 'Sky "textures/test/sky"' test_output/stages.log || { echo "::error::the skybox should be set up"; exit 1; }
cmp -s test_output/stages_2.png test_output/stages_3.png && { echo "::error::the terminal screen should scroll"; exit 1; } || true
grep -q "Material stages: 2 overlays, 1 sprites, 4 glass surfaces, 1 flares" test_output/stages.log || { echo "::error::overlay stages, sprites and glass should be built"; exit 1; }
grep -q "X-ray: 1 stages (xrayRenderMap windows and _scratch2 panes), 1 entities with an x-ray skin" test_output/stages.log || { echo "::error::the x-ray window and its entity's x-ray copy should be built"; exit 1; }
grep -q "Lights of a spectrum (only for surfaces of that spectrum; left out): 1" test_output/stages.log || { echo "::error::the light of a spectrum should be left out"; exit 1; }
grep -q "Special stages: 2 heat haze glass surfaces, 2 reflections" test_output/stages.log || { echo "::error::the heat haze pane and the cube map reflections should be built"; exit 1; }
run_test guis testmap "W:1,O:notarget,G:-150 -60 0,A:180,P:10,W:0.4,S,G:385 200 0,A:90,P:22,W:0.4,S,Q"
grep -q 'Rendered "guis/test_panel.gui" (8 windows)' test_output/guis.log || { echo "::error::the panel GUI should be rendered"; exit 1; }
grep -q 'Rendered "guis/test_status.gui" (6 windows)' test_output/guis.log || { echo "::error::the status GUI should be rendered"; exit 1; }
# joint boxes only without the open md5 casters (the default since 0.22.0)
run_test hulls testmap "W:0.5,O:r_md5ShadowClosed 0,O:r_md5ShadowTris 0,W:1.5,O:notarget,G:470 -170 0,A:45,P:-20,W:0.5,S,Q" "CD3_MD5_OPEN_CASTERS=0"
grep -q "casts with 6 joint boxes" test_output/hulls.log || { echo "::error::big md5 meshes should cast with joint boxes"; exit 1; }
run_test closedcast testmap "W:0.5,O:r_md5ShadowTris 0,W:1.5,O:notarget,G:470 -170 0,A:45,P:-20,W:0.5,S,Q"
grep -q 'Shadows: "models/md5/test/blob.md5mesh" has 76 triangles, closed: casts with its triangles' test_output/closedcast.log || { echo "::error::closed md5 meshes should cast with their own triangles"; exit 1; }
run_test lights testmap "W:1,O:notarget,G:420 -60 0,A:0,W:0.6,O:lights,S,W:0.4,O:lights,W:0.7,O:lights,Q"
test "$(grep 'Lights: light_4 ' test_output/lights.log | sort -u | wc -l)" -ge 2 || { echo "::error::the pulsing light should change color"; exit 1; }
run_test triggers testmap "W:1,O:notarget,G:200 0 0,A:0,W:2,G:330 0 0,W:1.5,G:700 200 96,A:30,W:0.3,S,W:1.5,O:actors,Q"
grep -q "Trigger trigger_once_1 fired" test_output/triggers.log || { echo "::error::walking into trigger_once_1 should fire it"; exit 1; }
grep -q "Light light_trig on" test_output/triggers.log || { echo "::error::trigger_relay_1 should switch light_trig on"; exit 1; }
grep -q "test_walker_1: state_Done" test_output/triggers.log || { echo "::error::the trigger should make test_walker_1 walk to its path_corner (AI script)"; exit 1; }
grep -q "Script: testmap main" test_output/triggers.log || { echo "::error::the map script's main should run"; exit 1; }
grep -q "test_trigger_called by trigger_once_1" test_output/triggers.log || { echo "::error::trigger_once_1's call key should run its script function"; exit 1; }
grep -q "Spawned 4 movers.*4 bound entities" test_output/triggers.log || { echo "::error::door_1, door_2, spinner_1 and plat_1 should be movers; door_light_1, the walkers' def_attach barrels and shaken_1 bound"; exit 1; }
grep -q "Bind anchors: 1 entities without a model" test_output/triggers.log || { echo "::error::shaker_1 (no model, shaken_1 bound to it) should get a bind anchor"; exit 1; }
run_test cinematic testmap "W:1,O:notarget,G:340 -340 0,A:90,W:1,S,W:3.5,S,Q"
grep "Screenshot" test_output/cinematic.log | sed -n 1p | grep -q "cinematic test_cam_1" || { echo "::error::trigger_once_cin should start the camera test_cam_1"; exit 1; }
grep -q 'Animated animated_blob_1 plays "walk"' test_output/cinematic.log || { echo "::error::the cinematic should start the idAnimated blob"; exit 1; }
grep -q "md5 models (5 with heads)" test_output/cinematic.log || { echo "::error::the idAnimated blob, xray_blob_1, cinematic_blob_1, test_walker_1 and test_stepper_1 should get their def_head"; exit 1; }
grep -q "Teleport to info_player_teleport_1" test_output/cinematic.log || { echo "::error::the camera's end should teleport the player"; exit 1; }
grep "Screenshot" test_output/cinematic.log | sed -n 2p | grep -Eq "eye 500 (200|199.9)" || { echo "::error::the player should be at info_player_teleport_1 after the cinematic"; exit 1; }
run_test monster testmap "W:1,O:god,G:740 300 96,A:0,W:4,O:actors,S,Q"
grep -q "blob_scripted_1 hits the player" test_output/monster.log || { echo "::error::the scripted monster should chase and hit the player (AI script, melee frame command)"; exit 1; }
run_test projectile testmap "W:1,O:god,G:560 300 0,A:0,W:3,S,Q"
grep -q "Projectile of blob_scripted_1 hits the player" test_output/projectile.log || { echo "::error::the scripted monster's range anim should throw a projectile that hits the player"; exit 1; }
run_test route testmap "W:1,O:god,G:760 300 96,A:0,W:1.5,G:-100 -200 0,A:45,W:26,O:aas blob_scripted_1,S,Q"
grep -q "blob_scripted_1 in area 1" test_output/route.log || { echo "::error::blob_scripted_1 should follow the AAS route from the balcony through the doorway into room A"; exit 1; }
run_test talk testmap "W:1,O:notarget,O:activate test_walker_1,W:6,G:-80 130 0,A:-90,W:0.3,U,W:1,S,W:2,Q"
grep -q "Talking to test_walker_1" test_output/talk.log || { echo "::error::the use key in front of test_walker_1 should talk to it"; exit 1; }
run_test ranged testmap "W:1,O:god,G:420 -250 0,A:30,O:activate blob_ranged_1,W:0.4,S,W:4,O:actors,Q"
grep -q "Projectile of blob_ranged_1 hits the player" test_output/ranged.log || { echo "::error::blob_ranged_1's homing balls (create_missile / launch_missile, attackMissile) should hit the player"; exit 1; }
run_test flyer testmap "W:1,O:god,G:420 -250 0,A:60,O:activate blob_flyer_1,W:1.5,S,W:4,O:actors,Q"
grep -q "blob_flyer_1 hits the player (damage_test_charge, 9)" test_output/flyer.log || { echo "::error::the flying blob_flyer_1 should charge into the player (MOVETYPE_FLY, chargeAttack)"; exit 1; }
run_test dodge testmap "W:1,O:god,G:420 -250 0,A:90,O:activate blob_dodger_1,W:6,S,O:actors,Q"
grep -q "blob_dodger_1 at its combat node" test_output/dodge.log || { echo "::error::blob_dodger_1 should go to combat_node_1 (getCombatNode, the player in its cone)"; exit 1; }
grep -q "blob_dodger_1 dodged" test_output/dodge.log || { echo "::error::blob_dodger_1 should dodge (testAnimMove, the evade anim moving it)"; exit 1; }
run_test flyroute testmap "W:1,O:god,G:-100 -200 0,A:0,O:activate blob_flyer_1,W:20,O:actors,Q"
awk '/blob_flyer_1: / { x = $0; sub(/.* at /, "", x); split(x, p, " "); last = p[1] } END { exit !(last != "" && last + 0 < 240) }' test_output/flyroute.log || { echo "::error::blob_flyer_1 should fly its AAS route through the doorway into room A"; exit 1; }
run_test throw testmap "W:1,O:god,G:420 -250 0,A:90,O:activate blob_thrower_1,W:1,S,W:1,Q"
grep -q "blob_thrower_1 throws moveable_barrel_1" test_output/throw.log || { echo "::error::blob_thrower_1 should choose the barrel to throw (chooseObjectToThrow)"; exit 1; }
grep -q "moveable_barrel_1 hits the player" test_output/throw.log || { echo "::error::the thrown barrel should hit the player (idMoveable damage)"; exit 1; }
run_test stepper testmap "W:1,O:notarget,G:-100 -200 0,A:0,O:activate test_stepper_1,W:2,O:actors,Q"
grep -q "Script: test_stepper_1 stepped" test_output/stepper.log || { echo "::error::test_stepper_1 should play its evade_left anim"; exit 1; }
awk '/test_stepper_1: / { x = $0; sub(/.* at /, "", x); split(x, p, " "); y = p[2] } END { exit !(y != "" && y + 0 > -40 && y + 0 < -32) }' test_output/stepper.log || { echo "::error::test_stepper_1 should move 64 left by its anim (characters move by their animations)"; exit 1; }
run_test items testmap "W:1,O:notarget,G:-40 -210 0,W:0.2,G:0 -210 0,W:0.2,G:40 -210 0,W:0.2,G:-80 -210 0,W:0.2,G:80 -210 0,W:0.2,G:-140 -210 0,W:0.2,G:80 -210 0,W:0.2,O:inventory,Q"
grep -q "Picked up item_armor_1" test_output/items.log || { echo "::error::touching an item should pick it up"; exit 1; }
if grep -q "Picked up item_medkit_1" test_output/items.log; then echo "::error::the medkit should stay (full health)"; exit 1; fi
grep -q "weapon_test_shotgun (clip 4)" test_output/items.log || { echo "::error::the shotgun pickup should give the weapon and its clip"; exit 1; }
grep -q "Picked up item_armor_2" test_output/items.log || { echo "::error::the key's targets should let item_armor_2 (triggerFirst) be picked up"; exit 1; }
grep -q "armor 50/100" test_output/items.log || { echo "::error::two armor pickups should give 50 armor"; exit 1; }
run_test weapons testmap "W:1,O:notarget,G:420 -250 0,A:0,W:1,X,W:0.6,S,O:reload,W:1.5,O:weapon 0,W:1.5,X,W:0.6,O:give all,O:weapon 2,W:1.8,X,W:0.6,S,O:inventory,Q"
grep -q "Weapon 1: weapon_test_pistol (script weapon_test_gun" test_output/weapons.log || { echo "::error::the pistol should run its weapon script"; exit 1; }
grep -q "Weapon weapon_test_pistol fires 1 (clip 11" test_output/weapons.log || { echo "::error::the pistol should fire from its clip"; exit 1; }
grep -q "Weapon 0: weapon_test_fists" test_output/weapons.log || { echo "::error::weapon 0 should switch to the fists"; exit 1; }
grep -q "Weapon weapon_test_shotgun fires 8" test_output/weapons.log || { echo "::error::the shotgun should fire 8 pellets"; exit 1; }
grep -q "1 weapon_test_pistol (clip 12)" test_output/weapons.log || { echo "::error::the pistol should have reloaded"; exit 1; }
run_test fall testmap "W:1,O:notarget,G:420 -250 200,W:3,O:inventory,Q"
grep -q "damage_softfall (10)" test_output/fall.log || { echo "::error::a fall of about 200 units should do soft falling damage"; exit 1; }
grep -q "health 90/100" test_output/fall.log || { echo "::error::the soft fall should take 10 health"; exit 1; }
grep -q "Player sound snd_land_hard" test_output/fall.log || { echo "::error::a hard landing should play snd_land_hard"; exit 1; }
run_test pain testmap "W:1,G:760 300 96,A:0,W:3,S,Q"
grep -q "Player sound snd_pain_" test_output/pain.log || { echo "::error::the player should cry out when hit (snd_pain_*)"; exit 1; }
run_test powerups testmap "W:1,O:notarget,G:-220 120 0,W:1.5,G:-160 -160 0,A:45,W:0.3,S,G:-220 200 0,W:0.5,O:inventory,Q"
grep -q "Powerup powerup_berserk for 20 s" test_output/powerups.log || { echo "::error::the berserk pickup should give berserk for 20 s"; exit 1; }
grep -q "Weapon 0: weapon_test_fists" test_output/powerups.log || { echo "::error::berserk should switch to the fists"; exit 1; }
grep -q "Powerup powerup_invisibility for 20 s" test_output/powerups.log || { echo "::error::the invisibility pickup should give invisibility"; exit 1; }
run_test hurt testmap "W:1,O:notarget,G:740 -200 96,A:-45,W:0.5,O:give armor 50,O:hurt damage_test_projectile,W:0.05,S,W:1,S,Q"
grep -q "Player sound snd_hitArmor" test_output/hurt.log || { echo "::error::armor taking a hit should play snd_hitArmor"; exit 1; }
awk '/Screenshot/ { x = $0; sub(/.* eye /, "", x); split(x, p, " "); last = p[1] } END { exit !(last != "" && last + 0 < 730) }' test_output/hurt.log || { echo "::error::knockback should push the player back"; exit 1; }
run_test body testmap "W:1,O:notarget,O:pm_thirdPerson 1,G:-160 -160 0,A:45,W:0.5,S,G:-220 120 0,W:1,G:-160 -160 0,A:45,W:0.3,S,G:-220 200 0,W:0.5,G:-160 -160 0,A:45,W:0.3,S,O:pm_thirdPerson 0,GO:1 0 3 run,O:stamina,G:-160 -160 0,A:45,W:0.5,O:hurt damage_test_projectile 1 up,W:1,Q"
grep -q 'Player model "models/md5/test/player.md5mesh" (skin "skins/test/player")' test_output/body.log || { echo "::error::player_test's body should be spawned with its skin"; exit 1; }
grep -q 'Player skin "skins/test/player_berserk"' test_output/body.log || { echo "::error::berserk should switch the body to the _berserk skin"; exit 1; }
grep -q 'Player skin "skins/test/player_invis"' test_output/body.log || { echo "::error::invisibility should switch the body to skin_invisibility"; exit 1; }
grep -qE 'Stamina 2[0-2]\.[0-9] of 24' test_output/body.log || { echo "::error::running 3 s should use 3 s of stamina"; exit 1; }
grep -qE 'Knockback: thrown up 1[78]\.[0-9] units' test_output/body.log || { echo "::error::a knockback from below should throw the player up about 18.8 units"; exit 1; }
run_test crouch testmap "W:1,O:notarget,G:40 80 0,A:0,W:0.5,GO:1 0 1.5,S,G:40 80 0,A:0,O:crouch 1,W:0.6,GO:1 0 3 max=80,O:crouch 0,W:0.6,O:crouch,S,GO:1 0 1 crouch,W:1,O:crouch,O:pm_thirdPerson 1,O:pm_thirdPersonAngle 180,O:pm_thirdPersonRange 110,G:-40 -40 0,A:45,W:1,S,O:pm_thirdPerson 0,O:pm_thirdPersonDeath 1,O:ragdoll 0,O:kill,W:2,S,Q"
awk '/Screenshot/ { x = $0; sub(/.* eye /, "", x); split(x, p, " "); print p[1]; exit }' test_output/crouch.log | awk '{ exit !($1 < 100) }' || { echo "::error::standing, the crawl bar should stop the player"; exit 1; }
test "$(grep -c 'crouched yes, eye height 32.0' test_output/crouch.log)" -ge 2 || { echo "::error::the player should stay crouched under the crawl bar"; exit 1; }
grep -q "Player stands up" test_output/crouch.log || { echo "::error::past the crawl bar the player should stand up"; exit 1; }
grep -q 'Weapon weapon_test_pistol world model "models/md5/weapons/test_pistol/worldpistol.md5mesh" on joint "arm_r"' test_output/crouch.log || { echo "::error::the pistol's world model should be in the body's hand"; exit 1; }
grep -q "Player body plays death" test_output/crouch.log || { echo "::error::the dead body should play its death anim"; exit 1; }
awk '/Screenshot/ { last = $0 } END { exit !(last ~ / eye -40 -40 10[ .,]/) }' test_output/crouch.log || { echo "::error::dead, the eye should be 10 above the floor"; exit 1; }
run_test bodyanim testmap "W:1,O:notarget,O:pm_thirdPerson 1,O:pm_thirdPersonAngle 150,O:pm_thirdPersonRange 110,G:-40 -40 0,A:45,W:1,X,W:0.03,S,W:1,O:crouch 1,W:0.15,S,W:1,O:crouch 0,W:0.15,S,W:1,Q"
grep -q "Muzzle flash of weapon_test_pistol's world model" test_output/bodyanim.log || { echo "::error::in third person the flash should come from the world model's flash joint"; exit 1; }
grep -q "Player body plays crouch_down" test_output/bodyanim.log || { echo "::error::crouching should play crouch_down"; exit 1; }
grep -q "Player body plays crouch_up" test_output/bodyanim.log || { echo "::error::standing up should play crouch_up"; exit 1; }
run_test brass testmap "W:1,O:notarget,G:-40 -40 0,A:45,W:1,X,W:2,O:pm_thirdPerson 1,O:pm_thirdPersonAngle 160,O:pm_thirdPersonRange 120,G:-20 -20 0,W:0.5,X,W:0.1,S,W:1.5,O:hurt damage_test_projectile 1000,W:0.25,S,W:3,S,Q"
grep -q "Brass of weapon_test_pistol from the view model" test_output/brass.log || { echo "::error::a shot should eject brass from the view model's eject joint"; exit 1; }
grep -q "Brass of weapon_test_pistol from the world model" test_output/brass.log || { echo "::error::in third person brass should come from the world model's eject joint"; exit 1; }
grep -q "Brass lands at" test_output/brass.log || { echo "::error::the brass should land"; exit 1; }
grep -q 'Player body ragdoll: articulated figure "test_player"' test_output/brass.log || { echo "::error::the dead body should become its articulated figure's ragdoll"; exit 1; }
grep -q "Player body ragdoll settled" test_output/brass.log || { echo "::error::the ragdoll should settle"; exit 1; }
run_test reverb testmap "W:1,O:notarget,O:reverb,G:420 -250 0,A:0,W:0.5,O:reverb,O:s_useEAXReverb 0,W:0.3,Q"
grep -q "Found efxs/testmap.efx: 3 effects" test_output/reverb.log || { echo "::error::efxs/testmap.efx should be loaded"; exit 1; }
grep -q 'Effect "room_a" (area 0, location "room_a")' test_output/reverb.log || { echo "::error::room A should get its reverb by location (info_location)"; exit 1; }
grep -q 'Effect "1" (area 1, location "room_b")' test_output/reverb.log || { echo "::error::room B should get its reverb by area number"; exit 1; }
grep -q "Off (s_useEAXReverb 0)" test_output/reverb.log || { echo "::error::s_useEAXReverb 0 should turn the reverb off"; exit 1; }
