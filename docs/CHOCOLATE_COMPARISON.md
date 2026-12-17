# Chocolate DOOM-3-BFG comparison

The same views in this port and in Chocolate DOOM-3-BFG (github.com/klaussilveira/chocolate-doom3-bfg, the reference for the Doom 3 BFG data, roadmap item 13), on the 47 maps of the BFG edition: Doom 3's 27, Resurrection of Evil's 12 and the Lost Mission's 8. Taken 2026-11-19, before the BFG light scale (below).

How it is made: `tools/tour_maps.ps1 -BasePath "F:\GogGalaxyGames\DOOM 3 BFG" -Route -OutDir playthrough_bfg` plays every map's route (console `route all`) and takes its screenshots; `tools/chocolate_refs.ps1 -Logs playthrough_bfg -OutDir chocolate_ref2` puts Chocolate DOOM-3-BFG's eye at every third of them (`setviewpos`, HUD and weapon hidden, `g_fov 90`) on a fresh load of the map and writes this table, a text file per map and a sheet per map (`<map>_compare.jpg`, ours left). The output folders are not in the repository (screenshots of id Software's data). The columns are those of `docs/DHEWM3_COMPARISON.md`; views where our eye was outside every area (`area -1` in the screenshot line: the route's eye in a wall or a parked monorail car, where Doom 3 draws every area and this port almost nothing) are left out and counted in the last column.

## The playthrough

All 47 maps load and play to their end with no exception and no shader error; every map with a next one loads it (deltax's route stops short of its end, `game/hell` loads after it); 15 stalls over 0.3 s in all (6.5 s). `playthrough_bfg/summary.txt` has each map's numbers.

Played again 2026-11-20 (`playthrough_bfg2`) after BFG brush entities without surfaces were built empty (the script movers' anchors the `.bproc` leaves out, on 41 of the 47 maps): again no exceptions, every map with a next one loads it, deltax's route still stops short. The "Not supported" lines went from 1958 to 591 (mars_city1 27 to 0, mc_underground 35 to 6, erebus3 235 to 17); 392 of the rest are comm1's mover events on `func_mover`s that scripts spawn (`func_mover_spawned_N`: `setModel`, `time`, `move`, `rotateOnce`...), 50 more in commoutside. The run was from a copy with another exe name, so NVIDIA's shader disk cache started empty: 175 stalls over 0.3 s (108 s), against 13; played again with the cache warm, erebus4 had 3 (17 cold) and le_enpro1 0 (17 cold). Frame rates are capped at 60 by vertical sync now, so the medians don't compare with the first run's.

Six maps played again 2026-12-13 (`route_bfg6`: mars_city2, delta2a, hell1, erebus2, phobos2, le_underground) after the sound shaders came only from `sound/`'s own files: no exceptions, no shader errors, no stalls, nothing not supported, 358 of the baseline's 359 scripted events (the missing one is hell1's `setGuardian` warning, gone); loads 20 to 30% faster than 2026-11-21. The sound shaders left without sound have no files in Doom 3 BFG either (the fat zombie's `attackmelee_1`..`3`, `delta2a_columncrawlersight`; the log says `has no sound files`). The routes link more shader programs in a map than before (mars_city2 45 against 21, hell1 202 against 167: eight shadow lights, the noSelfShadow passes), compiled in parallel without a stall; `tour_maps.ps1` counted the next map's start too.

## All maps, default settings

| Map | Views | Luma here | Luma chocolate | Median luma difference | Views within 15% | Median image difference | Views under 5 | Left out (outside areas) |
|---|---|---|---|---|---|---|---|---|
| admin | 14 | 17.8 | 22.9 | 34% | 3 | 7.8 | 2 | 0 |
| alphalabs1 | 16 | 10.2 | 15.2 | 36% | 5 | 6.1 | 7 | 2 |
| alphalabs2 | 12 | 14.2 | 10.9 | 57% | 2 | 5.4 | 5 | 3 |
| alphalabs3 | 9 | 13.7 | 20.3 | 49% | 0 | 7.0 | 2 | 2 |
| alphalabs4 | 22 | 15.9 | 21.3 | 21% | 6 | 5.8 | 9 | 0 |
| caverns1 | 20 | 2.8 | 19.6 | 84% | 0 | 6.7 | 5 | 3 |
| caverns2 | 8 | 2.6 | 11.9 | 85% | 0 | 3.8 | 5 | 2 |
| comm1 | 20 | 15.4 | 16.8 | 35% | 4 | 6.1 | 6 | 0 |
| commoutside | 26 | 15.9 | 16.1 | 46% | 8 | 6.3 | 8 | 4 |
| cpu | 13 | 9.5 | 10.9 | 60% | 3 | 6.5 | 6 | 2 |
| cpuboss | 13 | 23.0 | 27.0 | 52% | 2 | 8.4 | 2 | 3 |
| delta1 | 27 | 18.0 | 14.4 | 52% | 6 | 7.4 | 7 | 1 |
| delta2a | 14 | 12.1 | 20.2 | 46% | 0 | 6.8 | 3 | 2 |
| delta2b | 17 | 10.9 | 16.9 | 43% | 3 | 5.6 | 6 | 3 |
| delta3 | 16 | 16.8 | 25.0 | 39% | 1 | 8.3 | 2 | 1 |
| delta4 | 2 | 8.5 | 14.3 | 21% | 1 | 4.6 | 1 | 1 |
| delta5 | 4 | 15.7 | 14.1 | 44% | 1 | 5.1 | 1 | 3 |
| deltax | 4 | 10.2 | 16.6 | 48% | 1 | 6.0 | 2 | 3 |
| enpro | 17 | 16.6 | 20.9 | 42% | 3 | 5.2 | 7 | 1 |
| erebus1 | 7 | 7.2 | 4.6 | 74% | 0 | 4.9 | 4 | 3 |
| erebus2 | 13 | 6.4 | 5.1 | 56% | 2 | 2.8 | 13 | 0 |
| erebus3 | 12 | 17.2 | 24.8 | 30% | 0 | 7.4 | 1 | 4 |
| erebus4 | 10 | 13.4 | 30.5 | 56% | 1 | 9.1 | 3 | 1 |
| erebus5 | 17 | 30.8 | 24.2 | 41% | 5 | 9.2 | 4 | 2 |
| erebus6 | 12 | 14.1 | 13.6 | 26% | 4 | 4.7 | 7 | 2 |
| hell1 | 31 | 13.9 | 10.8 | 32% | 6 | 3.7 | 23 | 4 |
| hell | 19 | 14.2 | 12.4 | 26% | 6 | 3.5 | 17 | 2 |
| hellhole | 6 | 7.3 | 17.4 | 47% | 1 | 4.9 | 3 | 5 |
| le_enpro1 | 22 | 19.1 | 20.4 | 31% | 5 | 6.7 | 6 | 0 |
| le_enpro2 | 18 | 14.8 | 12.1 | 70% | 3 | 5.2 | 8 | 0 |
| le_exis1 | 11 | 22.8 | 30.5 | 47% | 3 | 10.0 | 0 | 0 |
| le_exis2 | 12 | 15.5 | 22.9 | 45% | 2 | 6.8 | 2 | 1 |
| le_hell | 24 | 14.2 | 16.6 | 37% | 2 | 4.8 | 13 | 7 |
| le_hell_post | 20 | 17.8 | 23.7 | 29% | 4 | 6.7 | 7 | 4 |
| le_underground2 | 19 | 13.9 | 15.7 | 53% | 1 | 5.7 | 7 | 0 |
| le_underground | 10 | 15.3 | 16.0 | 31% | 1 | 5.5 | 3 | 1 |
| mars_city1 | 5 | 19.4 | 26.1 | 26% | 1 | 7.7 | 1 | 2 |
| mars_city2 | 14 | 28.0 | 31.6 | 26% | 4 | 11.3 | 0 | 2 |
| mc_underground | 22 | 14.9 | 18.2 | 40% | 4 | 6.3 | 8 | 1 |
| monorail | 26 | 6.5 | 17.6 | 54% | 3 | 5.6 | 13 | 9 |
| phobos1 | 22 | 10.8 | 14.7 | 47% | 1 | 5.2 | 11 | 1 |
| phobos2 | 19 | 16.2 | 29.1 | 35% | 1 | 7.8 | 5 | 2 |
| phobos3 | 21 | 13.2 | 14.1 | 26% | 7 | 6.0 | 9 | 2 |
| phobos4 | 11 | 10.2 | 3.3 | 65% | 0 | 3.5 | 10 | 0 |
| recycling1 | 20 | 14.8 | 18.4 | 19% | 10 | 5.0 | 10 | 3 |
| recycling2 | 19 | 8.2 | 12.6 | 45% | 2 | 4.1 | 12 | 1 |
| site3 | 15 | 14.7 | 21.0 | 42% | 3 | 8.3 | 6 | 1 |
| **all** | 731 | | | 41% | 131 | 6.0 | 292 | 96 |

## Fresh loads, the Doom 3 BFG look (2026-11-20)

`tools/chocolate_refs.ps1 -Logs playthrough_bfg -Fresh -OutDir chocolate_fresh`: both engines load each map and go to the same views at once (the route's views of the table above are mid-game: doors open, lights switched), both with Doom 3 BFG's look (lights x1.5, `g_fov` 80 across 16:9) and this port's fog lights. Against the route comparison above: views under an image difference of 5 292 of 731 -> 414 of 701, median image difference 6.0 -> 4.3, median luma of the maps 14.2 against Chocolate DOOM-3-BFG's 16.9 -> 18.5 against 17.6 (this port is now darker on 21 maps of 47, was 46).

| Map | Views | Luma here | Luma chocolate | Median luma difference | Views within 15% | Median image difference | Views under 5 | Left out (outside areas) |
|---|---|---|---|---|---|---|---|---|
| admin | 14 | 27.4 | 23.8 | 44% | 3 | 8.1 | 5 | 0 |
| alphalabs1 | 15 | 12.8 | 13.9 | 29% | 4 | 3.7 | 10 | 3 |
| alphalabs2 | 12 | 13.4 | 11.2 | 35% | 3 | 4.3 | 7 | 3 |
| alphalabs3 | 8 | 18.9 | 18.6 | 27% | 3 | 4.7 | 4 | 3 |
| alphalabs4 | 21 | 21.1 | 22.6 | 33% | 3 | 4.4 | 12 | 1 |
| caverns1 | 19 | 12.2 | 21.0 | 39% | 2 | 4.5 | 12 | 4 |
| caverns2 | 8 | 5.0 | 14.5 | 69% | 1 | 3.0 | 5 | 2 |
| comm1 | 19 | 12.9 | 17.2 | 32% | 5 | 3.6 | 12 | 1 |
| commoutside | 26 | 17.0 | 17.0 | 30% | 8 | 3.9 | 16 | 4 |
| cpu | 13 | 13.1 | 10.9 | 47% | 2 | 3.7 | 8 | 2 |
| cpuboss | 13 | 26.7 | 24.6 | 25% | 4 | 7.6 | 5 | 3 |
| delta1 | 26 | 20.3 | 17.9 | 33% | 5 | 4.7 | 15 | 2 |
| delta2a | 14 | 17.2 | 20.4 | 30% | 4 | 4.0 | 9 | 2 |
| delta2b | 17 | 12.5 | 15.1 | 27% | 4 | 3.0 | 11 | 3 |
| delta3 | 16 | 23.1 | 26.0 | 21% | 6 | 5.8 | 7 | 1 |
| delta4 | 2 | 10.5 | 15.6 | 17% | 1 | 2.4 | 2 | 1 |
| delta5 | 4 | 18.1 | 14.3 | 31% | 1 | 3.1 | 3 | 3 |
| deltax | 3 | 16.4 | 14.9 | 10% | 2 | 3.9 | 3 | 4 |
| enpro | 17 | 24.2 | 19.7 | 21% | 8 | 4.2 | 14 | 1 |
| erebus1 | 6 | 10.7 | 4.7 | 33% | 2 | 1.9 | 6 | 4 |
| erebus2 | 13 | 4.6 | 6.6 | 32% | 5 | 1.7 | 12 | 0 |
| erebus3 | 12 | 21.4 | 25.1 | 25% | 4 | 3.9 | 8 | 4 |
| erebus4 | 10 | 22.9 | 30.6 | 37% | 1 | 7.0 | 3 | 1 |
| erebus5 | 18 | 47.0 | 23.5 | 73% | 2 | 11.2 | 4 | 1 |
| erebus6 | 11 | 23.3 | 11.4 | 81% | 0 | 4.2 | 6 | 3 |
| hell1 | 21 | 11.9 | 11.3 | 46% | 6 | 3.6 | 14 | 14 |
| hell | 11 | 14.9 | 13.2 | 19% | 2 | 4.0 | 9 | 10 |
| hellhole | 10 | 20.6 | 15.4 | 51% | 3 | 6.2 | 3 | 1 |
| le_enpro1 | 22 | 30.6 | 18.3 | 39% | 5 | 5.1 | 10 | 0 |
| le_enpro2 | 18 | 12.1 | 12.5 | 32% | 4 | 3.2 | 11 | 0 |
| le_exis1 | 11 | 29.2 | 32.7 | 24% | 3 | 6.5 | 3 | 0 |
| le_exis2 | 12 | 23.3 | 27.7 | 22% | 4 | 5.0 | 6 | 1 |
| le_hell | 24 | 13.9 | 17.6 | 29% | 4 | 3.7 | 17 | 7 |
| le_hell_post | 13 | 19.4 | 22.6 | 30% | 4 | 7.6 | 5 | 11 |
| le_underground2 | 19 | 18.5 | 16.9 | 33% | 2 | 4.1 | 13 | 0 |
| le_underground | 10 | 19.9 | 15.9 | 29% | 1 | 4.4 | 5 | 1 |
| mars_city1 | 5 | 30.0 | 27.1 | 62% | 1 | 7.4 | 2 | 2 |
| mars_city2 | 14 | 29.8 | 33.0 | 28% | 2 | 6.7 | 3 | 2 |
| mc_underground | 22 | 18.5 | 18.8 | 29% | 7 | 4.7 | 12 | 1 |
| monorail | 26 | 12.9 | 18.0 | 48% | 4 | 3.7 | 15 | 9 |
| phobos1 | 22 | 12.2 | 15.3 | 25% | 4 | 3.2 | 17 | 1 |
| phobos2 | 19 | 22.8 | 27.1 | 25% | 4 | 5.1 | 9 | 2 |
| phobos3 | 21 | 22.1 | 15.4 | 22% | 7 | 4.2 | 13 | 2 |
| phobos4 | 11 | 5.6 | 3.6 | 33% | 3 | 1.3 | 11 | 0 |
| recycling1 | 20 | 22.8 | 18.9 | 46% | 2 | 4.6 | 12 | 3 |
| recycling2 | 18 | 14.1 | 13.1 | 25% | 5 | 2.4 | 16 | 2 |
| site3 | 15 | 21.1 | 23.3 | 19% | 7 | 3.7 | 9 | 1 |
| **all** | 701 | | | 32% | 167 | 4.3 | 414 | 126 |

The worst maps are mostly views from inside walls: Chocolate DOOM-3-BFG pushes the player out of a wall after `setviewpos`, this port's noclip stays there (erebus5's views 12 to 16 look at a wall from up close here, at a room there). erebus5's 2 fog lights cover less than half of every area's box, so no area there was fogged.

After the fog lights became Doom 3's fog pass (the depth curve exactly, the fade at the box's top, the box's far faces, every surface a fog light touches; `tools/chocolate_ours.ps1 -OutDir chocolate_fog`, the same Chocolate DOOM-3-BFG views): all maps 413 views under 5 (414 before), median difference 4.3; the fog maps: caverns1 16 of 19 (was 12 in this table), median luma 18.1 against 21.0 (12.2); caverns2 luma 10.1 against 14.5 (5.0); delta1 15 of 26 (15); erebus5 is unchanged (14 areas fogged now: its views are in walls). Other maps differ only by their moving lights and monsters.

With fog on entities too (brush entities, static and md5 models whose box touches a fog light; `chocolate_fog3`): caverns1 17 of 19 views under 5, median difference 1.9, median luma 22.6 against 21.0; caverns2 6 of 8, 2.4, luma 14.8 against 14.5. delta1, erebus5, hell1 and recycling1 are about the same.

## The three worst maps fixed (2026-12-09)

`tools/chocolate_ours.ps1 -Maps hellhole,hell,erebus5 -RefDir chocolate_fresh5 -OutDir chocolate_fix5`: this port shot again at the views of the table below, after roadmap 31 (g)'s fixes (blend lights, no triggers in noclip, material decls named with an extension, beams under a `maskcolor` stage, no gun and HUD in our shots). The table below had hellhole at 46%, hell at 39%, erebus5 at 45%.

| Map | Views | Luma here | Luma chocolate | Median luma difference | Views within 15% | Median image difference | Views under 5 | Left out (outside areas) |
|---|---|---|---|---|---|---|---|---|
| erebus5 | 17 | 24.4 | 23.6 | 12% | 10 | 2.8 | 13 | 2 |
| hell | 19 | 7.6 | 12.4 | 19% | 7 | 2.6 | 17 | 2 |
| hellhole | 6 | 12.4 | 17.6 | 8% | 4 | 1.6 | 5 | 5 |

hell's views 2 and 3 were darker here: their rocks have vertex blended materials, whose second interaction set wasn't drawn. With it (`chocolate_fix6`, the same views):

| Map | Views | Luma here | Luma chocolate | Median luma difference | Views within 15% | Median image difference | Views under 5 | Left out (outside areas) |
|---|---|---|---|---|---|---|---|---|
| caverns2 | 8 | 14.1 | 14.7 | 20% | 3 | 1.8 | 8 | 2 |
| erebus2 | 13 | 5.5 | 5.8 | 7% | 9 | 0.9 | 13 | 0 |
| erebus5 | 17 | 24.9 | 23.6 | 13% | 10 | 2.6 | 13 | 2 |
| erebus6 | 11 | 16.7 | 11.2 | 14% | 6 | 1.6 | 10 | 3 |
| hell1 | 30 | 11.4 | 12.1 | 9% | 18 | 1.3 | 27 | 5 |
| hell | 19 | 12.7 | 12.4 | 12% | 10 | 1.9 | 19 | 2 |
| hellhole | 6 | 12.4 | 17.6 | 8% | 4 | 1.6 | 5 | 5 |
| le_hell | 24 | 12.9 | 17.4 | 15% | 12 | 2.8 | 19 | 7 |
| le_hell_post | 20 | 23.6 | 20.3 | 15% | 10 | 5.5 | 8 | 4 |

erebus5's view 3 (-7112 672.5 223.5, yaw 90) is brighter here (17.6 against 5.6) because only the strongest light casts shadows here (`r_shadowLights 1`) and every light does there: with `O:r_shadowLights 8` the view matches. Measured 2026-12-09 (GTX 950, `perf` within one run): Mars City 1's start 19.0 ms a frame with 1 shadow light, 21.4 with 2, 22.5 with 4, 27.1 with 8; caverns1's start 16.8 to 19.8, 21.0, 22.2, 28.5.

## Fresh loads after item 31's fixes (2026-12-09)

`tools/chocolate_refs.ps1 -Logs playthrough_bfg -Fresh -OutDir chocolate_fresh5` (40 minutes for the 47 maps, this port's runs beside Chocolate DOOM-3-BFG's; no map's views froze), after roadmap item 31's fixes (Doom 3's shadow rule, translucent lit surfaces added, Doom 3's light strength, the lights-per-shape cap, `trigger_fade`'s targets). Against the 2026-11-20 fresh table: median luma difference 32% -> 18%, views within 15% of Chocolate DOOM-3-BFG's luma 167 -> 318, views under an image difference of 5 414 -> 474, median image difference 4.3 -> 3.4; the maps' median luma 19.8 against Chocolate DOOM-3-BFG's 17.9 (this port darker on 18 maps of 47).

| Map | Views | Luma here | Luma chocolate | Median luma difference | Views within 15% | Median image difference | Views under 5 | Left out (outside areas) |
|---|---|---|---|---|---|---|---|---|
| admin | 14 | 19.8 | 26.5 | 15% | 7 | 3.4 | 9 | 0 |
| alphalabs1 | 15 | 12.5 | 13.9 | 8% | 11 | 3.0 | 13 | 3 |
| alphalabs2 | 12 | 20.1 | 11.6 | 30% | 5 | 3.2 | 8 | 3 |
| alphalabs3 | 8 | 20.4 | 18.0 | 16% | 4 | 3.5 | 6 | 3 |
| alphalabs4 | 21 | 20.7 | 22.6 | 13% | 11 | 2.7 | 15 | 1 |
| caverns1 | 19 | 24.0 | 20.6 | 11% | 13 | 1.6 | 17 | 4 |
| caverns2 | 8 | 13.9 | 14.7 | 26% | 2 | 1.9 | 7 | 2 |
| comm1 | 19 | 20.6 | 18.8 | 36% | 7 | 3.3 | 12 | 1 |
| commoutside | 26 | 18.0 | 16.6 | 17% | 12 | 4.7 | 14 | 4 |
| cpu | 13 | 12.1 | 8.7 | 32% | 3 | 3.4 | 9 | 2 |
| cpuboss | 13 | 29.1 | 28.0 | 21% | 4 | 10.2 | 1 | 3 |
| delta1 | 26 | 17.7 | 17.7 | 26% | 10 | 3.4 | 17 | 2 |
| delta2a | 14 | 19.8 | 24.1 | 23% | 6 | 7.3 | 6 | 2 |
| delta2b | 17 | 15.7 | 15.2 | 18% | 7 | 2.5 | 13 | 3 |
| delta3 | 16 | 18.9 | 25.1 | 13% | 8 | 3.2 | 13 | 1 |
| delta4 | 2 | 13.9 | 13.6 | 3% | 2 | 1.1 | 2 | 1 |
| delta5 | 4 | 15.6 | 14.4 | 12% | 3 | 2.2 | 3 | 3 |
| deltax | 3 | 11.7 | 21.4 | 22% | 1 | 4.8 | 2 | 4 |
| enpro | 17 | 20.7 | 21.1 | 14% | 10 | 3.9 | 9 | 1 |
| erebus1 | 6 | 8.7 | 4.7 | 4% | 5 | 1.5 | 6 | 4 |
| erebus2 | 13 | 10.3 | 5.8 | 21% | 5 | 1.7 | 12 | 0 |
| erebus3 | 12 | 22.5 | 25.4 | 9% | 9 | 2.8 | 11 | 4 |
| erebus4 | 10 | 35.5 | 34.2 | 13% | 6 | 5.7 | 4 | 1 |
| erebus5 | 18 | 32.2 | 23.4 | 45% | 5 | 6.3 | 6 | 1 |
| erebus6 | 11 | 17.2 | 11.2 | 26% | 5 | 2.4 | 10 | 3 |
| hell1 | 21 | 15.0 | 13.8 | 29% | 7 | 3.2 | 14 | 14 |
| hell | 15 | 8.3 | 12.4 | 39% | 3 | 3.1 | 12 | 6 |
| hellhole | 10 | 15.8 | 17.4 | 46% | 1 | 5.1 | 5 | 1 |
| le_enpro1 | 22 | 22.2 | 17.9 | 23% | 8 | 3.8 | 13 | 0 |
| le_enpro2 | 18 | 9.2 | 12.8 | 12% | 10 | 2.3 | 14 | 0 |
| le_exis1 | 11 | 33.2 | 32.6 | 22% | 3 | 5.4 | 5 | 0 |
| le_exis2 | 12 | 20.1 | 27.0 | 16% | 5 | 5.1 | 5 | 1 |
| le_hell | 24 | 13.1 | 17.4 | 13% | 13 | 2.5 | 19 | 7 |
| le_hell_post | 20 | 22.4 | 20.3 | 15% | 10 | 5.5 | 7 | 4 |
| le_underground2 | 19 | 15.8 | 17.2 | 15% | 10 | 2.6 | 14 | 0 |
| le_underground | 10 | 18.2 | 15.8 | 7% | 9 | 3.5 | 7 | 1 |
| mars_city1 | 5 | 29.1 | 28.1 | 7% | 3 | 5.1 | 2 | 2 |
| mars_city2 | 14 | 29.7 | 33.0 | 10% | 10 | 5.3 | 6 | 2 |
| mc_underground | 22 | 21.5 | 18.9 | 25% | 9 | 3.9 | 14 | 1 |
| monorail | 26 | 20.6 | 18.0 | 23% | 10 | 2.5 | 16 | 9 |
| phobos1 | 22 | 13.8 | 15.3 | 16% | 9 | 3.2 | 15 | 1 |
| phobos2 | 19 | 24.0 | 26.8 | 14% | 10 | 3.9 | 14 | 2 |
| phobos3 | 21 | 20.9 | 16.3 | 20% | 8 | 3.6 | 15 | 2 |
| phobos4 | 11 | 5.8 | 4.9 | 35% | 3 | 1.3 | 11 | 0 |
| recycling1 | 20 | 21.0 | 19.0 | 25% | 7 | 2.6 | 16 | 3 |
| recycling2 | 18 | 15.4 | 14.0 | 21% | 4 | 2.3 | 16 | 2 |
| site3 | 15 | 23.6 | 22.4 | 20% | 5 | 4.1 | 9 | 1 |
| **all** | 712 | | | 18% | 318 | 3.4 | 474 | 115 |

Over 30% brighter here: alphalabs2 (20.1 against 11.6), cpu, erebus1, erebus2, erebus5, erebus6; over 30% darker: admin (19.8 against 26.5), delta3, deltax, hell, le_enpro2, le_exis2, le_hell. The worst median luma differences are hellhole (46%), erebus5 (45%, views inside walls), hell (39%), comm1 (36%), phobos4 (35%) and cpu (32%).

## Fresh loads after the worst maps' fixes (2026-12-09)

`tools/chocolate_refs.ps1 -Logs playthrough_bfg -Fresh -OutDir chocolate_fresh6` (about 40 minutes for the 47 maps), after the three worst maps' fixes (blend lights, no triggers in noclip, material names with an extension, masked beams), vertex blended materials and four shadow lights by default; the gun and the HUD are hidden in both engines' shots now (the 2026-12-09 table above still had ours). Against `chocolate_fresh5`: median luma difference 18% -> 13%, views within 15% of Chocolate DOOM-3-BFG's luma 318 -> 402, views under an image difference of 5 474 -> 559, median image difference 3.4 -> 2.7; the maps' median luma 17.7 against Chocolate DOOM-3-BFG's 17.0 (this port darker on 26 maps of 47). Biggest gains: erebus5 45% -> 6%, hellhole 46% -> 15%, hell 39% -> 16%, hell1 29% -> 6%, comm1 36% -> 15%, alphalabs2 30% -> 13%.

Two maps got worse, from the references rather than this port: in enpro (14% -> 53%) Chocolate DOOM-3-BFG's views this run are somewhere else than its `setviewpos` put them in the last run (view 3: 27.8 -> 49.8 at the same place, view 4 29.4 -> 12.5), and this port's view 1 had a gray haze over it (luma 85; a run of that view alone: 30.9, against Chocolate DOOM-3-BFG's 31.8: a fade still running at that shot); deltax counts only 3 views and Chocolate DOOM-3-BFG's view 2 changed by itself (23.7 -> 6.0). phobos2's view 2 is brighter (20 -> 36, Chocolate DOOM-3-BFG 20.4) only because the gun no longer covers the middle of it.

| Map | Views | Luma here | Luma chocolate | Median luma difference | Views within 15% | Median image difference | Views under 5 | Left out (outside areas) |
|---|---|---|---|---|---|---|---|---|
| admin | 14 | 19.4 | 24.0 | 15% | 7 | 3.2 | 10 | 0 |
| alphalabs1 | 15 | 9.1 | 13.9 | 5% | 11 | 2.3 | 13 | 3 |
| alphalabs2 | 12 | 17.7 | 11.6 | 13% | 6 | 2.5 | 10 | 3 |
| alphalabs3 | 8 | 18.9 | 19.0 | 4% | 7 | 2.2 | 7 | 3 |
| alphalabs4 | 21 | 20.8 | 20.3 | 10% | 14 | 3.3 | 11 | 1 |
| caverns1 | 19 | 24.0 | 20.6 | 12% | 11 | 1.6 | 17 | 4 |
| caverns2 | 8 | 13.7 | 13.0 | 23% | 2 | 1.6 | 8 | 2 |
| comm1 | 19 | 19.0 | 17.0 | 15% | 9 | 2.6 | 14 | 1 |
| commoutside | 26 | 18.9 | 17.0 | 17% | 12 | 3.0 | 21 | 4 |
| cpu | 13 | 10.8 | 8.9 | 21% | 5 | 2.3 | 10 | 2 |
| cpuboss | 13 | 26.4 | 24.8 | 17% | 6 | 6.6 | 4 | 3 |
| delta1 | 26 | 17.1 | 17.8 | 14% | 13 | 2.8 | 21 | 2 |
| delta2a | 14 | 17.6 | 20.5 | 15% | 7 | 2.4 | 14 | 2 |
| delta2b | 17 | 16.5 | 15.0 | 13% | 9 | 2.5 | 13 | 3 |
| delta3 | 16 | 22.4 | 26.5 | 14% | 8 | 4.4 | 8 | 1 |
| delta4 | 2 | 13.4 | 13.6 | 1% | 2 | 1.1 | 2 | 1 |
| delta5 | 4 | 14.4 | 14.4 | 2% | 4 | 1.8 | 3 | 3 |
| deltax | 3 | 14.8 | 15.1 | 43% | 0 | 4.1 | 2 | 4 |
| enpro | 17 | 19.7 | 22.8 | 53% | 2 | 8.8 | 4 | 1 |
| erebus1 | 6 | 4.7 | 4.7 | 3% | 6 | 0.6 | 6 | 4 |
| erebus2 | 13 | 5.3 | 5.8 | 9% | 9 | 1.0 | 13 | 0 |
| erebus3 | 12 | 22.1 | 25.8 | 11% | 9 | 2.5 | 11 | 4 |
| erebus4 | 10 | 33.4 | 34.0 | 10% | 6 | 5.8 | 5 | 1 |
| erebus5 | 17 | 23.9 | 23.8 | 6% | 13 | 2.4 | 14 | 2 |
| erebus6 | 11 | 16.7 | 13.0 | 13% | 7 | 1.7 | 9 | 3 |
| hell1 | 30 | 12.1 | 12.1 | 6% | 23 | 1.1 | 28 | 5 |
| hell | 19 | 11.5 | 12.8 | 16% | 9 | 2.0 | 19 | 2 |
| hellhole | 6 | 12.4 | 17.6 | 15% | 3 | 1.6 | 5 | 5 |
| le_enpro1 | 22 | 21.5 | 27.6 | 18% | 9 | 4.2 | 13 | 0 |
| le_enpro2 | 18 | 8.2 | 12.3 | 12% | 12 | 2.1 | 14 | 0 |
| le_exis1 | 11 | 27.2 | 31.5 | 16% | 5 | 3.6 | 10 | 0 |
| le_exis2 | 12 | 20.6 | 26.6 | 15% | 6 | 4.1 | 9 | 1 |
| le_hell | 24 | 13.1 | 16.9 | 12% | 13 | 2.5 | 21 | 7 |
| le_hell_post | 20 | 23.2 | 25.4 | 7% | 14 | 3.0 | 16 | 4 |
| le_underground2 | 19 | 15.1 | 16.7 | 14% | 10 | 2.5 | 13 | 0 |
| le_underground | 10 | 17.1 | 16.0 | 13% | 5 | 3.6 | 9 | 1 |
| mars_city1 | 5 | 30.2 | 27.1 | 12% | 3 | 4.4 | 3 | 2 |
| mars_city2 | 14 | 32.2 | 33.0 | 11% | 12 | 3.8 | 10 | 2 |
| mc_underground | 22 | 21.5 | 19.2 | 12% | 13 | 3.4 | 15 | 1 |
| monorail | 26 | 20.8 | 16.9 | 14% | 14 | 2.4 | 18 | 9 |
| phobos1 | 22 | 13.2 | 15.2 | 16% | 11 | 2.0 | 20 | 1 |
| phobos2 | 19 | 24.5 | 27.0 | 19% | 9 | 3.7 | 13 | 2 |
| phobos3 | 21 | 17.6 | 15.4 | 14% | 11 | 2.8 | 18 | 2 |
| phobos4 | 11 | 3.7 | 8.1 | 24% | 4 | 1.1 | 11 | 0 |
| recycling1 | 20 | 19.8 | 19.2 | 11% | 13 | 1.6 | 18 | 3 |
| recycling2 | 18 | 14.2 | 13.2 | 18% | 6 | 1.5 | 16 | 2 |
| site3 | 15 | 21.9 | 22.2 | 8% | 12 | 2.2 | 10 | 1 |
| **all** | 720 | | | 13% | 402 | 2.7 | 559 | 107 |

Over 30% brighter here: alphalabs2 (17.7 against 11.6); over 30% darker: alphalabs1 (9.1 against 13.9), hellhole, le_enpro2, phobos4. The worst median luma differences after enpro and deltax: phobos4 (24%), caverns2 (23%), cpu (21%), phobos2 (19%), le_enpro1 (18%).

## After the sweep of shadows, lifts, fog and skies (2026-12-12)

This port shot again (`tools/chocolate_ours.ps1 -RefDir chocolate_fresh7 -OutDir chocolate_fix10`) at the views of the Chocolate DOOM-3-BFG run `chocolate_fresh7`, 47 maps. Against this port's shots of that run: median luma difference 12% -> 10%, views within 15% of the luma 418 -> 471, views under an image difference of 5 581 -> 637 of 720, median image difference 2.6 -> 1.9. Two runs of the same build differ by a few views: many lamps flicker.

What changed: open meshes cast shadows, parallel lights, light boxes around their origin, fog by triangle, each area's own sky, lifts shown and lit on every floor, lamps bound by scripts, Doom 3 BFG's eye 3 units ahead (see the changelog).

Not differences of this port: le_enpro2's views 5 and 14 (a cutscene in the reference), enpro's 17 and site3's 15 (our eye in a wall), deltax's 2 and commoutside's 4 (lights that fade or pulse), phobos1's 19 and admin's 1 (flickering lamps). Not looked into: le_enpro1's view 13 (all white in the reference), phobos1's 9, mc_underground's 7, cpuboss's 13. Open: comm1's view 19 (a metal panel there, sky here), enpro's view 1 (a brighter haze here), caverns2's view 3 (a black rim at the edge of the void, an eye outside the playable space).

| Map | Views | Luma here | Luma chocolate | Median luma difference | Views within 15% | Median image difference | Views under 5 | Left out (outside areas) |
|---|---|---|---|---|---|---|---|---|
| admin | 14 | 24.6 | 26.2 | 6% | 12 | 1.6 | 12 | 0 |
| alphalabs1 | 15 | 12.5 | 13.9 | 7% | 10 | 1.4 | 14 | 3 |
| alphalabs2 | 12 | 17.6 | 11.2 | 8% | 7 | 1.8 | 10 | 3 |
| alphalabs3 | 8 | 18.7 | 17.8 | 6% | 7 | 1.2 | 7 | 3 |
| alphalabs4 | 21 | 22.0 | 22.3 | 7% | 17 | 1.9 | 19 | 1 |
| caverns1 | 19 | 23.9 | 21.0 | 8% | 15 | 1.4 | 18 | 4 |
| caverns2 | 8 | 13.2 | 13.0 | 30% | 2 | 1.5 | 7 | 2 |
| comm1 | 19 | 19.3 | 14.7 | 16% | 8 | 2.5 | 14 | 1 |
| commoutside | 26 | 16.9 | 16.9 | 9% | 18 | 2.3 | 24 | 4 |
| cpu | 13 | 13.8 | 9.1 | 15% | 6 | 2.2 | 11 | 2 |
| cpuboss | 13 | 27.0 | 24.5 | 13% | 9 | 2.5 | 10 | 3 |
| delta1 | 26 | 18.7 | 17.9 | 13% | 14 | 2.2 | 23 | 2 |
| delta2a | 14 | 18.1 | 21.2 | 10% | 9 | 2.4 | 13 | 2 |
| delta2b | 17 | 15.5 | 15.2 | 10% | 14 | 1.6 | 17 | 3 |
| delta3 | 16 | 20.1 | 25.4 | 9% | 13 | 2.2 | 15 | 1 |
| delta4 | 2 | 13.3 | 15.2 | 6% | 2 | 1.4 | 2 | 1 |
| delta5 | 4 | 14.7 | 14.4 | 3% | 3 | 1.6 | 4 | 3 |
| deltax | 3 | 15.7 | 20.6 | 19% | 1 | 2.9 | 2 | 4 |
| enpro | 17 | 19.5 | 19.7 | 10% | 12 | 1.5 | 12 | 1 |
| erebus1 | 6 | 4.7 | 4.7 | 3% | 6 | 0.6 | 6 | 4 |
| erebus2 | 13 | 4.6 | 6.6 | 8% | 8 | 0.6 | 13 | 0 |
| erebus3 | 12 | 22.9 | 25.9 | 10% | 9 | 2.2 | 11 | 4 |
| erebus4 | 10 | 34.6 | 34.6 | 10% | 7 | 4.2 | 6 | 1 |
| erebus5 | 17 | 25.9 | 23.7 | 6% | 14 | 2.2 | 15 | 2 |
| erebus6 | 11 | 16.7 | 12.1 | 16% | 5 | 1.2 | 11 | 3 |
| hell1 | 30 | 10.7 | 11.3 | 5% | 25 | 0.7 | 29 | 5 |
| hell | 19 | 13.2 | 12.8 | 16% | 9 | 1.5 | 18 | 2 |
| hellhole | 6 | 12.4 | 17.6 | 8% | 4 | 1.4 | 5 | 5 |
| le_enpro1 | 22 | 22.1 | 19.4 | 25% | 9 | 2.5 | 14 | 0 |
| le_enpro2 | 18 | 8.1 | 12.4 | 9% | 12 | 2.0 | 15 | 0 |
| le_exis1 | 11 | 27.4 | 31.9 | 12% | 7 | 2.6 | 11 | 0 |
| le_exis2 | 12 | 22.7 | 26.4 | 9% | 9 | 3.0 | 12 | 1 |
| le_hell | 24 | 16.4 | 16.9 | 4% | 20 | 0.9 | 24 | 7 |
| le_hell_post | 20 | 23.4 | 24.3 | 6% | 13 | 2.7 | 15 | 4 |
| le_underground2 | 19 | 16.3 | 16.7 | 7% | 13 | 1.7 | 19 | 0 |
| le_underground | 10 | 16.1 | 15.8 | 8% | 7 | 2.3 | 10 | 1 |
| mars_city1 | 5 | 32.8 | 27.2 | 19% | 2 | 3.9 | 4 | 2 |
| mars_city2 | 14 | 33.2 | 32.8 | 8% | 11 | 3.0 | 11 | 2 |
| mc_underground | 22 | 21.5 | 18.9 | 13% | 13 | 2.8 | 18 | 1 |
| monorail | 26 | 16.4 | 16.8 | 6% | 20 | 0.9 | 24 | 9 |
| phobos1 | 22 | 17.6 | 17.2 | 18% | 9 | 2.2 | 17 | 1 |
| phobos2 | 19 | 24.9 | 28.2 | 14% | 11 | 2.7 | 17 | 2 |
| phobos3 | 21 | 16.2 | 15.4 | 16% | 10 | 2.1 | 19 | 2 |
| phobos4 | 11 | 4.9 | 6.1 | 21% | 4 | 1.0 | 11 | 0 |
| recycling1 | 20 | 19.7 | 19.4 | 9% | 14 | 1.3 | 18 | 3 |
| recycling2 | 18 | 14.1 | 13.2 | 17% | 8 | 1.2 | 17 | 2 |
| site3 | 15 | 21.6 | 22.1 | 8% | 13 | 1.9 | 13 | 1 |
| **all** | 720 | | | 10% | 471 | 1.9 | 637 | 107 |

## After lights, stages, doors and panels (2026-12-12)

Shot again (`chocolate_fix16`) at the same views: median luma difference 10% -> 7%, views within 15% of the luma 471 -> 508, median image difference 1.9 -> 1.4, views under an image difference of 5 637 -> 663 of 720.

| Map | Views | Luma here | Luma chocolate | Median luma difference | Views within 15% | Median image difference | Views under 5 | Left out (outside areas) |
|---|---|---|---|---|---|---|---|---|
| admin | 14 | 25.2 | 26.2 | 4% | 13 | 1.3 | 13 | 0 |
| alphalabs1 | 15 | 15.5 | 13.9 | 7% | 10 | 1.0 | 14 | 3 |
| alphalabs2 | 12 | 20.5 | 11.2 | 9% | 7 | 1.4 | 11 | 3 |
| alphalabs3 | 8 | 19.7 | 17.8 | 7% | 8 | 1.2 | 8 | 3 |
| alphalabs4 | 21 | 22.5 | 22.3 | 5% | 18 | 1.0 | 19 | 1 |
| caverns1 | 19 | 24.5 | 21.0 | 8% | 14 | 1.4 | 19 | 4 |
| caverns2 | 8 | 12.2 | 13.0 | 14% | 4 | 0.9 | 7 | 2 |
| comm1 | 19 | 16.7 | 14.7 | 22% | 6 | 1.8 | 16 | 1 |
| commoutside | 26 | 17.4 | 16.9 | 6% | 19 | 2.0 | 25 | 4 |
| cpu | 13 | 14.7 | 9.1 | 8% | 7 | 1.8 | 11 | 2 |
| cpuboss | 13 | 28.7 | 24.5 | 7% | 8 | 2.4 | 11 | 3 |
| delta1 | 26 | 18.6 | 17.9 | 5% | 17 | 1.8 | 25 | 2 |
| delta2a | 14 | 18.9 | 21.2 | 10% | 10 | 1.9 | 13 | 2 |
| delta2b | 17 | 16.2 | 15.2 | 7% | 12 | 1.0 | 17 | 3 |
| delta3 | 16 | 25.6 | 25.4 | 3% | 14 | 1.2 | 15 | 1 |
| delta4 | 2 | 13.6 | 15.2 | 5% | 2 | 0.9 | 2 | 1 |
| delta5 | 4 | 14.7 | 14.4 | 3% | 3 | 1.4 | 4 | 3 |
| deltax | 3 | 18.5 | 20.6 | 27% | 0 | 5.5 | 1 | 4 |
| enpro | 17 | 19.9 | 19.7 | 4% | 16 | 1.0 | 15 | 1 |
| erebus1 | 6 | 4.9 | 4.7 | 4% | 6 | 0.3 | 6 | 4 |
| erebus2 | 13 | 5.0 | 6.6 | 11% | 8 | 0.6 | 13 | 0 |
| erebus3 | 12 | 26.0 | 25.9 | 6% | 10 | 1.8 | 11 | 4 |
| erebus4 | 10 | 35.9 | 34.6 | 9% | 7 | 2.9 | 8 | 1 |
| erebus5 | 17 | 27.8 | 23.7 | 14% | 10 | 2.1 | 15 | 2 |
| erebus6 | 11 | 16.8 | 12.1 | 10% | 7 | 1.2 | 11 | 3 |
| hell1 | 30 | 10.9 | 11.3 | 5% | 25 | 0.6 | 29 | 5 |
| hell | 19 | 13.6 | 12.8 | 12% | 11 | 1.4 | 19 | 2 |
| hellhole | 6 | 13.2 | 17.6 | 16% | 3 | 1.0 | 5 | 5 |
| le_enpro1 | 22 | 22.9 | 19.4 | 21% | 9 | 2.0 | 15 | 0 |
| le_enpro2 | 18 | 8.8 | 12.4 | 6% | 12 | 1.2 | 16 | 0 |
| le_exis1 | 11 | 32.1 | 31.9 | 5% | 10 | 1.5 | 11 | 0 |
| le_exis2 | 12 | 25.8 | 26.4 | 4% | 10 | 1.8 | 12 | 1 |
| le_hell | 24 | 16.7 | 16.9 | 4% | 22 | 0.8 | 24 | 7 |
| le_hell_post | 20 | 20.3 | 24.3 | 6% | 13 | 1.6 | 19 | 4 |
| le_underground2 | 19 | 17.4 | 16.7 | 4% | 18 | 0.8 | 19 | 0 |
| le_underground | 10 | 16.9 | 15.8 | 8% | 8 | 1.8 | 9 | 1 |
| mars_city1 | 5 | 30.4 | 27.2 | 14% | 3 | 3.5 | 4 | 2 |
| mars_city2 | 14 | 33.8 | 32.8 | 5% | 12 | 2.2 | 13 | 2 |
| mc_underground | 22 | 21.7 | 18.9 | 4% | 16 | 1.9 | 19 | 1 |
| monorail | 26 | 16.8 | 16.8 | 5% | 21 | 0.6 | 24 | 9 |
| phobos1 | 22 | 14.4 | 17.2 | 15% | 11 | 1.7 | 20 | 1 |
| phobos2 | 19 | 27.6 | 28.2 | 10% | 14 | 1.7 | 18 | 2 |
| phobos3 | 21 | 22.6 | 15.4 | 13% | 14 | 2.0 | 17 | 2 |
| phobos4 | 11 | 4.4 | 6.1 | 14% | 6 | 0.9 | 11 | 0 |
| recycling1 | 20 | 20.2 | 19.4 | 11% | 15 | 1.1 | 18 | 3 |
| recycling2 | 18 | 14.9 | 13.2 | 16% | 9 | 1.1 | 17 | 2 |
| site3 | 15 | 22.8 | 22.1 | 12% | 10 | 1.6 | 14 | 1 |
| **all** | 720 | | | 7% | 508 | 1.4 | 663 | 107 |

What changed: mirrored bumps, md5 seams, crowded surfaces, lights behind closed doors, Doom 3 BFG's YCoCg diffuse maps and highlights, fog lights as lights, lamps' flares, every material stage, doors' keys and lamps, the panels' animated materials. Found by this run and fixed after it: a fog light turned upside down (phobos3's light_52651, views 7 and 11; also erebus1 and erebus2 have one) fades in over its bottom.

Not differences of this port, shot several times to make sure: admin's 1, comm1's 5, enpro's 1 (a burst of steam), mars_city2's 11, phobos1's 15 and 17, phobos2's 2 (`lights/square_strobe`: one frame in twelve), caverns1's 22 (a swinging lamp) flicker or move and match in another moment. hellhole's 6 is an eye outside the level (the reference shows what the last view left in its frame buffer, dhewm3 black). mars_city1's 5: the script's intro switches the room's lights on, the reference was taken before. le_enpro1's 11 to 13 are white flashes in the reference, recycling1's 9 steam. comm1's 8 is a machine in another part of its swing, its 19 an indoor wall the reference draws over the sky; cpuboss's 13 and commoutside's 12 pulse.

Eight of the maps after the fog at the eye and the lamps' sounds (`chocolate_fix17`): 21 views better by over 0.5, 2 worse (admin's 11 flickers, hellhole's 5); median luma difference 5%, recycling1 11% -> 4%, recycling2 18% -> 6%; erebus3's fogged pixels are within one step of 255 of the reference's.

## After light levels, normals and stage colors (2026-12-13)

Shot again (`chocolate_fix21`) at the same views: median luma difference 7% -> 5%, views within 15% of the luma 508 -> 550, median image difference 1.4 -> 1.1, views under an image difference of 5 663 -> 673 of 720. Then with eight shadow lights chosen by the view, `noSelfShadow` and lamps' glow following their light (`chocolate_fix22`, the table below): 4%, 556, 1.0, 675 (60 views closer, 21 further off, all of those flicker: shot 10 times, each has shots as close as before). With Doom 3's light direction per vertex (`chocolate_fix23`): views within 15% of the luma 556 -> 567, views under 5 675 -> 678 (erebus5's 5 9.3 -> 5.3, erebus3's 9 8.1 -> 3.5, phobos1's 14 6.4 -> 0.6; the two that got further off, enpro's 1 and delta3's 11, shot 10 times are as close as before: a flickering lamp and the map's first frames). With the highlights' half vector made at the vertexes too (`chocolate_fix24`): 560 and 676, every change a flickering lamp when shot 10 times (best shots as close as before); mc_underground's 22 (the door 14 units away, its highlight band on the ledge) 50 -> 39 against 38.9 while the rotating lamp `fly_around2_light` is away (it circles at 100 degrees a second, `rotary` in the map's script, and passes the view for about a second of every 3.6). With the `.cm` brushes no longer casting for any light with a precomputed volume (`chocolate_fix25`; before, only with one shadow light or for parallel ones): views within 15% of the luma 560 -> 581, under an image difference of 5 676 -> 677; recycling1's 20 (the canyon floor under `light_4601`, whose clip hull shadowed it whenever a second shadow light was chosen) 6.3 -> 0.6, phobos1's 14 6.2 -> 0.6; the views that got worse are as close as before when shot 10 times (lamps, first frames). Of the steady differences left over 5: mars_city1's 5 is the opening's state (the room ahead lights up when the intro ends, `trigger_remove_light` fires `trigger_relay_41`; the reference shoots during the intro): with `trigger trigger_relay_41` in Chocolate's console before the view, 9.8 -> 23.6 of luma against our 24.7, an image difference of 1.3, le_enpro1's 12, 13, 19 and 20 are references all white or all black, hell1's 21 had green squares around the orbs only in the reference: the BFG ammo's glass, a `map _white` stage with `blend add` we left out (drawn since, `chocolate_fix26`: 26.1 against 26.7 of luma; views under 5 677 -> 680, the worse ones lamps when shot 10 times); of the other views over 5 in `chocolate_fix26`, shot 10 times or looked at: admin's 1 and phobos2's 2 are lamps (best 1.9, 1.3), deltax's 2 is Chocolate's red alarm light, phobos3's 16 a flat green reference, monorail's 22 a monster's pose, alphalabs4's 4 and 5 have the same luma, the whole view shifted about 20 pixels (an eye close to a door, placed differently); comm1's 19 is an eye 906 high, above the playable space, where Chocolate draws the inside of a building (area 41, behind portals 42 to 46 at z 288) through its unmodeled outside, which we don't draw even with every area on (`r_useportals 0`); hellhole's 6 and caverns2's 3 are eyes outside the playable space. recycling1's 9 is an eye inside a small door model (`func_static_1567`, picked at distance 0), which Doom 3 pushes out a few units (hellhole's 6: Chocolate's `getviewpos` says -809.3 for our -806.3). Shot again (`chocolate_fresh8`, `-Fresh`) for le_enpro1, le_hell_post, mars_city1 and hell1: le_enpro1's views over 5 7 -> 3, the three left all white in Chocolate (255 of luma). Shot right after the load instead (600 frames, then the view), le_enpro1's 19 and 21 match: 21.9 against 20.8 of luma (image difference 0.7) and 30.1 against 29.3 (0.8); the white comes later in Chocolate's run. hellhole's 6: our eye there (Chocolate's own `getviewpos`, -809.3 5216.0 113.9) is in the cave's open space (area 0, nothing within reach of a pick, the floor 1400 below), while Chocolate's picture shows rock floor, lava and a pile of bricks close by at no height of that spot here: its player starts on the lift, and the view Chocolate draws may follow it. le_hell_post's 2 (its lava, 84 of luma here against 46 over the lower part of the reference) matches when Chocolate is shot at the view right after the load (`setviewpos -14423.9 -11751.7 -610.2 -74`, 60 frames: lava 83.8 against 83.9, the view 52.0 against 52.8, the same fine pattern and the boat): the reference shot comes later in the map's script, when the lava is darker. Chocolate's console scripts that wait 1500 frames before the view never ran here (no screenshot): keep its probes' waits short (600).

| Map | Views | Luma here | Luma chocolate | Median luma difference | Views within 15% | Median image difference | Views under 5 | Left out (outside areas) |
|---|---|---|---|---|---|---|---|---|
| admin | 14 | 24.0 | 26.2 | 4% | 12 | 1.2 | 13 | 0 |
| alphalabs1 | 15 | 15.3 | 13.9 | 3% | 12 | 0.9 | 14 | 3 |
| alphalabs2 | 12 | 11.6 | 11.2 | 2% | 11 | 0.6 | 12 | 3 |
| alphalabs3 | 8 | 18.6 | 17.8 | 2% | 7 | 0.8 | 8 | 3 |
| alphalabs4 | 21 | 21.9 | 22.3 | 3% | 18 | 0.9 | 19 | 1 |
| caverns1 | 19 | 21.1 | 21.0 | 2% | 18 | 0.5 | 19 | 4 |
| caverns2 | 8 | 11.4 | 13.0 | 3% | 7 | 0.2 | 7 | 2 |
| comm1 | 19 | 18.7 | 14.7 | 23% | 7 | 2.1 | 14 | 1 |
| commoutside | 26 | 15.2 | 16.9 | 6% | 20 | 1.3 | 25 | 4 |
| cpu | 13 | 19.6 | 9.1 | 10% | 7 | 1.5 | 11 | 2 |
| cpuboss | 13 | 24.8 | 24.5 | 4% | 12 | 1.4 | 13 | 3 |
| delta1 | 26 | 17.0 | 17.9 | 5% | 18 | 1.4 | 26 | 2 |
| delta2a | 14 | 19.9 | 21.2 | 13% | 7 | 1.9 | 13 | 2 |
| delta2b | 17 | 16.2 | 15.2 | 3% | 15 | 0.9 | 17 | 3 |
| delta3 | 16 | 24.6 | 25.4 | 3% | 15 | 1.0 | 16 | 1 |
| delta4 | 2 | 13.9 | 15.2 | 4% | 2 | 0.8 | 2 | 1 |
| delta5 | 4 | 14.0 | 14.4 | 3% | 4 | 0.7 | 4 | 3 |
| deltax | 3 | 12.2 | 20.6 | 20% | 1 | 2.2 | 2 | 4 |
| enpro | 17 | 19.9 | 19.7 | 4% | 16 | 0.8 | 16 | 1 |
| erebus1 | 6 | 4.7 | 4.7 | 2% | 6 | 0.2 | 6 | 4 |
| erebus2 | 13 | 4.9 | 6.6 | 10% | 10 | 0.5 | 13 | 0 |
| erebus3 | 12 | 23.9 | 25.9 | 3% | 11 | 1.3 | 11 | 4 |
| erebus4 | 10 | 32.7 | 34.6 | 4% | 8 | 1.9 | 10 | 1 |
| erebus5 | 17 | 25.3 | 23.7 | 6% | 13 | 1.2 | 16 | 2 |
| erebus6 | 11 | 12.9 | 12.1 | 7% | 8 | 0.6 | 11 | 3 |
| hell1 | 30 | 11.3 | 11.3 | 3% | 25 | 0.5 | 29 | 5 |
| hell | 19 | 13.6 | 12.8 | 8% | 12 | 1.4 | 19 | 2 |
| hellhole | 6 | 13.0 | 17.6 | 8% | 4 | 0.5 | 5 | 5 |
| le_enpro1 | 22 | 21.7 | 19.4 | 23% | 10 | 1.9 | 15 | 0 |
| le_enpro2 | 18 | 8.4 | 12.4 | 5% | 13 | 0.6 | 16 | 0 |
| le_exis1 | 11 | 31.3 | 31.9 | 5% | 9 | 1.4 | 11 | 0 |
| le_exis2 | 12 | 26.0 | 26.4 | 6% | 11 | 1.2 | 12 | 1 |
| le_hell | 24 | 16.4 | 16.9 | 4% | 21 | 0.6 | 23 | 7 |
| le_hell_post | 20 | 20.3 | 24.3 | 7% | 13 | 1.5 | 18 | 4 |
| le_underground2 | 19 | 16.9 | 16.7 | 4% | 19 | 0.7 | 19 | 0 |
| le_underground | 10 | 15.4 | 15.8 | 6% | 8 | 1.0 | 10 | 1 |
| mars_city1 | 5 | 25.2 | 27.2 | 8% | 3 | 1.4 | 4 | 2 |
| mars_city2 | 14 | 32.8 | 32.8 | 4% | 12 | 1.4 | 13 | 2 |
| mc_underground | 22 | 19.1 | 18.9 | 4% | 16 | 1.6 | 20 | 1 |
| monorail | 26 | 17.1 | 16.8 | 4% | 21 | 0.6 | 25 | 9 |
| phobos1 | 22 | 14.8 | 17.2 | 15% | 11 | 1.4 | 20 | 1 |
| phobos2 | 19 | 22.6 | 28.2 | 5% | 15 | 1.3 | 17 | 2 |
| phobos3 | 21 | 22.0 | 15.4 | 7% | 15 | 1.5 | 20 | 2 |
| phobos4 | 11 | 4.4 | 6.1 | 18% | 5 | 0.8 | 11 | 0 |
| recycling1 | 20 | 18.5 | 19.4 | 3% | 18 | 0.5 | 18 | 3 |
| recycling2 | 18 | 13.6 | 13.2 | 4% | 17 | 0.5 | 18 | 2 |
| site3 | 15 | 22.6 | 22.1 | 5% | 13 | 1.3 | 14 | 1 |
| **all** | 720 | | | 4% | 556 | 1.0 | 675 | 107 |

What changed: eight shadow lights chosen by the view (phobos1's 9 and delta1's 11 had lamps whose shadows were missing), `noSelfShadow` materials (characters, lamp grates), a lamp's glow with its light's shader (phobos1's 9: the vent lamp's flare stayed lit while its light strobed off), lit stages' colors (`rgb .5`: cpuboss' walls were twice as bright), models' own normals, the loudness of Doom 3 BFG's own sounds for flickering lamps (delta2a), two sided models lit once (recycling2's lift fence), precomputed shadow volumes as they are, one level per light for its lamp and its room.

Views still over an image difference of 5 or 15% of the luma, each shot 10 times about 0.4 s apart (`partcheck`'s flicker script): nearly all have shots as close as Chocolate DOOM-3-BFG's, which is one shot of a flickering, strobing or pulsing light (phobos2's 2: `lights/square_strobe` is on a quarter of the time, 6 times a second; cpu's 2 pulses). admin's 1 (the elevator door that the imp breaks, 42 here against 77) is lit by two lamps hanging from a swinging lamp's joint: ten shots here give 19 to 66, Chocolate DOOM-3-BFG's ten runs of that view 32 to 71 (best image difference 2.0). Chocolate DOOM-3-BFG shot again at delta2a's 15 gave a luma of 13.6 against its first 32.8 (the corridor's buzzing lamps), 4.0 from ours. Steady differences left were erebus5's 5 (a cave door 48 units away, 103 here against 84) and mc_underground's 22 (56 against 39). erebus5's 5 was the diffuse light's direction: Doom 3 computes the vector to the light at the vertexes, in each vertex's tangent space (`interaction.vertex`: `dot( vNormal, toLight )`...), and interpolates it; the door is two large triangles with smoothed normals, 26 units from its lamp `light_52300`, where the interpolated vector differs a lot from the per pixel one (1.05 times as bright here at the top of the view, 1.5 at the bottom; switched off, both views are black). Done like Doom 3 since (`Doom3Materials.VertexLightDirEffect`): 82.3 against 84 (image difference 4.7; with `r_skipSpecular 1` 66.8 against 69.7, from 84.6, even over the view). Ruled out on the way: the highlights' half vector (Doom 3 makes it at the vertexes too, but over the door's two triangles both give the same mean highlight), the light's box projection, falloff (`lights/defaultpointlight`'s), `light_center` (`lightsat`: `from -7340 768 240`, Doom 3 BFG's `globalLightOrigin`), the door's tangents and stored normals, its diffuse map's decoding. Chocolate DOOM-3-BFG's `r_skipSpecular` and `r_skipBump` work only from its command line (`+set` before `+map`): set by a console script after the map's load they change nothing. mc_underground's 22 is also a door up close (`func_door_32`, 14 units away), its highlight band elsewhere: Doom 3 makes the highlights' half vector at the vertexes too, the eye's half of it now as well (see below). Left over 5: the views explained in the sections above (cutscenes in the reference, our eye in a wall, a different state of the level).

## What differs

- **The view's state**: our route takes its screenshots mid-game (doors it opened, lights a trigger switched, a damage tint, monsters), Chocolate DOOM-3-BFG a fresh load seconds after the map starts. Most of the image differences over 5 are views where something else is open, on or alive. Comparing fresh loads (our port at Chocolate DOOM-3-BFG's views, `setviewpos`, eye height minus 68) removes most of it.
- **Light scale** (fixed after the table): Doom 3 BFG's renderer multiplies every light by `r_lightScale` 3, the 2004 renderer (and dhewm3) by 2, and the port matched the 2004 one: views were darker (median luma 10 against 18.5 in alphalabs1, 18.5 against 25.8 in delta3, 18.6 against 35.5 in phobos2). On BFG data lights are now 1.5 times as strong (`TDoom3Map.DataLightScale`, env `CD3_BFG_LIGHTSCALE=1` for the 2004 scale): fresh views 15.1, 27.3 and 26.8.
- **caverns1 and caverns2 stay darker** (median luma 2.8 and 2.6 against 19.6 and 11.9; 4.1 in caverns1 with the light scale): where no light reaches, Chocolate DOOM-3-BFG still shows the surfaces faintly and flat (luma 8 at `setviewpos -2517 -4270 3460 -102`, where `lightsat` finds only `light_5699`, 0.17 at the floor and nothing at the eye). Its source is not found yet (Chocolate DOOM-3-BFG has no ambient setting).
- **Position**: Chocolate DOOM-3-BFG's `setviewpos` drops the player onto a floor up to 16 below and pushes him out of walls, so a few views look at a wall ours sees past (delta3's first view).
- **Views from outside every area**: 96 of the 827 (left out above).

## Taking the references

- Doom 3 BFG's `g_fov` is 80; Doom 3's and this port's 90: the references are taken with `g_fov 90` (with 80 they were zoomed in: alphalabs4's views under an image difference of 5 went from 5 to 9 of 22 with 90).
- Maps that start with a cinematic (monorail 18.7 s, recycling1 11.9 s) wait 3000 frames instead of 900: Chocolate DOOM-3-BFG has no console command to skip one, and `setviewpos` doesn't move a cinematic's camera. (delta2a was on that list, but its scientist cinematic comes later in the level, from a trigger; its frozen views were the pause below.)
- Doom 3 BFG pauses the game while its window isn't the active one (`win_wndproc.cpp`: `com_pause` follows `WA_INACTIVE`): `setviewpos` still moves the player (`getviewpos` says so), but every later screenshot shows the same frame. That was the view that "froze now and then" (all 22 of delta2a's references in `chocolate_full` were one picture, 21 the same as the one before, after both tries). The script now sets `com_pause 0` at every view (`dhewm3_compare.py cfg --unpause`); a map whose views still froze is shot once more, and `dhewm3_compare.py compare` writes `Reference views frozen: N of M ...` when over half of them are the same as the one before, which `table` leaves out of the table and lists under it (`dhewm3_compare.py same <dir>` counts them).
- The runs keep out of the way and take half the time (2026-12-09): Chocolate DOOM-3-BFG's window goes past the screen's right edge, where Windows still draws it (minimized, Doom 3 BFG draws nothing and every screenshot is the same picture; `s_noSound 1` stops its screenshots, so the volume is `s_volume_dB -100`), its cfg sets `com_pause 0` before the first wait too, it waits 60 frames at a view (`-ViewWait`, 90 before), and with `-Fresh` this port's run (minimized, muted) plays at the same time (`-Serial` one after the other). admin and alphalabs1 took 98 s together instead of about 200, with the same numbers within the runs' spread (admin's Chocolate luma 23.8 against 26.2, the monsters' places differ from load to load).

A second fresh run of both games (`chocolate_fresh9`, the same code as `chocolate_fix26`) scores 657 of 720 views within an image difference of 5 instead of 680: every view that got worse changed on Chocolate's side (its two reference runs differ by 5 to 16 there: site3's 10 views, le_enpro2, alphalabs2, recycling1, phobos1, le_enpro1), while our shots of those views are the same as before (0.0 to 0.4), except comm1's 5 and 12 (flickering lamps). Chocolate's own runs differ that much from one to the next (doors, lamps, monsters, the time its scripts reach), so one reference run is a sample, not a target. The views over 5 in both runs, with the same shots on both sides, are all explained above: eye placement (alphalabs4 4 and 5, mc_underground 22: the picture about 10 pixels lower, erebus5 5: the same door, within 5% of luma, hellhole 6, caverns2 3, enpro 17, recycling1 9, site3 15, comm1 19), reference state (mars_city1 5, le_enpro1 12 and 13 white, le_enpro2 5 a cutscene frame, le_hell_post 2 and 4), flicker (phobos1 15, phobos2 2, commoutside 12, comm1 8) and a flat green reference (phobos3 16).

`chocolate_fix27` (vertex blended materials' highlights weighed by the vertex colors): within 15% of the luma 579 -> 586, the median image difference 1.0 -> 0.9, hell's 1.2 -> 0.6 (its views 3, 9, 11 were a third too bright: the lava set's highlights over the rock; with specular off they already matched). Under 5: 680 -> 678, the views that crossed lamps when shot 10 times (alphalabs1 6, comm1 5 and 12, erebus3 9, mars_city2 11, phobos1 14: best 0.3 to 3.3), and delta2a's 15, which both games show in two states (ours 35.9 or 15.2, Chocolate's references 34.3 or 15.6). Brightness biases left by map, the same in both reference runs: phobos1 about 10% darker (`lights/xray02`, a pulsing light over 13 areas: the shots' times differ), deltax 20% (Chocolate's red alarm).

`chocolate_fix28` (sky surfaces hide what is behind them): under 5 678 -> 679 of the 720 views inside an area, 730 -> 737 of 827 with the views outside every area (le_hell's 4, 22, 28: 11.7, 10.9, 9.0 -> 1.2, 2.0, 2.8); within 15% of the luma 586 -> 574, lamps: shot again, hell's 4 is 7.4 to 11.5 a second apart, hell1's 13 (a lava haze) 4.6 again, phobos2 18 of 21 again; cpu's 2 (3.8 -> 7.4) depends on the views before it (shot alone: 14.9, as before).

`chocolate_fix30` (a light behind a triangle doesn't light it, on normal mapped surfaces: cpu's view 3's top left corner is black like Chocolate's, its lamp `light_2418` is behind the panel): under 5 679 -> 680, within 15% of the luma 574 -> 582, median image difference 1.0 -> 0.9 (`chocolate_fix29`, the same test in the light's own code, 681 and 584; there screen derivatives are undefined, CGE calls it inside per light branches). enpro's 1 (2.5 -> 17.3) is a haze in the first frames after the load (shot alone 0.9; one of two shots with the test off 14.1); admin's 7 is its sound driven lamp. Also time, shot again several times: delta3's 11 (16 to 39 of luma over 8 s: `light_2265`, `lights/squarelight_breakable`, follows its neon buzz sound `breakable_light_neonbuzz`, so even at Chocolate's game time it differs, 40 against 20), cpu's 10 (`light_3769`, `lights/newalphagrate3_snd` driven by the strobe loop `loop_strobe_04`: 1.5 when it is on, 7.1 off), le_underground's 2 (the klaxon `entryKlaxon_spot`, switched on by `setup_world` and bound to the `func_rotating` bulb: its red beam sweeps the wall, 3.9 to 5.3), cpu's 7 (the left pillar's `light_3942`, `lights/square_flicker2`, a flash table: 19 to 47 of luma there in four shots 0.4 s apart, Chocolate 71; 3.7 at best).

Views off by over 15% of the luma where Chocolate's two reference runs agree (68 in `chocolate_fix27`), shot 10 times here: enpro 12 and phobos2 13 are lamps; cpu 3, delta2b 7, phobos3 9, erebus6 11 (brighter here) and le_hell 13 (darker) are steady. phobos3's 9 is time in Chocolate: its references have a large angular shadow over the pillars and the rock wall (14.3 of luma), while 12 shots of the same view a little later, with shadows and with `r_skipShadows 1`, are all 27.3: something moving through `light_52585` casts it at some moments (ours 20.8, `light_52585` 8.3 of it). delta2b's 7 is an idle imp 24 units ahead, lit by `light_1141` (ahead and to the right): a black silhouette in Chocolate's references (11.4), its arm lit like ours in a fresh Chocolate shot (17.0, 15.3 with `r_skipShadows 1`; ours 21.8, the per-vertex light direction and self-shadowing change nothing): its pose differs from shot to shot, and ours is a little brighter on its ribs.

le_hell's 13 (20.7 against 27.3, the same in every run since `chocolate_fix10`): through the window over the trim Chocolate shows the sky (red), we showed black. The window is a sky surface (`textures/skies/hellsky3`), which Doom 3 draws as geometry: it hides what is behind it. We left sky surfaces out and drew the sky as a background behind everything, so the lava river model `func_static_10281` (`hellfortress_styx.lwo`, `solid 0`: picks skip it, so `pick` found nothing there) showed through the window, its rock (vertex colors 0) unlit and black. Sky surfaces are now drawn with the sky's cube map in the view's direction, which hides the river (`SkySurfaceShape`; env `CD3_SKY_SURFACES=0` the old way). A first try was twice as bright as the background (le_hell's views 23 and 25 got worse): the additive shadow passes drew the unlit sky shapes twice; now they are a scene that receives no shadow volumes. le_hell: 30 of 31 views under 5 (25 before), mean 1.42 (2.51); 4, 22 and 28 went from 11.7, 10.9, 9.0 to 1.2, 1.9, 2.8; commoutside unchanged (its 10 and 16 differ by lamp flicker). Drawing them depth only, so the background shows through, didn't hide the river: CGE draws the opaque shapes front to back by their boxes, and the river's came first. The floor on the right also has a shadow here that Chocolate doesn't.

## Timed shots (2026-12-13)

`tools/chocolate_timed.ps1` shot Chocolate DOOM-3-BFG again at the views of cpu, delta3, le_underground, commoutside and admin with each shot's game time, and `chocolate_ours.ps1` took ours at the same times. Lamps driven by the time then mostly agree; ones driven by a sound's loudness (delta3 11, admin 7, cpu 10) can't: Doom 3 BFG starts a looping sound without a lead-in at a random point (idSoundEmitterLocal::StartSound), a new one each run, and tables stepping faster than a frame or two (cpu 7's `flashtable`) still differ by chance. delta3 against its timed shots: 16 of 17 views under 5, mean 1.8. A first timed run of delta3 came out from other places (6 to 18 against `chocolate_fresh7`); shot again, the same views were under 2.

## chocolate_fix31 (0.21.0, 2026-12-13)

After the light shader time fix and the lamp sounds' own start points: 680 of 720 views under 5 (680 in `chocolate_fix30`), 577 within 15% of the luma (582), median 0.9. 37 views moved by more than 1, both ways (lamps at other points of their tables and sounds); of the six that went over 5, phobos2's 7 shot five times 0.7 s apart is 1.9 to 5.6, cpuboss's 3 is 1.6 to 5.1. The others, the same way: comm1's 2 1.7 to 3.7, comm1's 17 1.1 to 4.4, deltax's 5 2.2 to 5.4, delta2a's 7 0.7 to 4.7 (lamps that flicker or follow a sound).

## chocolate_fix32 (2026-12-13)

With the near clip plane at Doom 3's 3: 684 of 720 views under 5 (680), 582 within 15% of the luma (577), median 0.9. 11 views went under 5 (alphalabs1's 6 by the near plane, 5.5 -> 1.6; the others lamps), 7 over: shot again, phobos1's 16 is 0.6 to 1.5, mc_underground's 7 has been 3.0 to 11.5 over the last six runs (a lamp), le_hell's 24 is 34.8 to 56.2 of luma from run to run against Chocolate's 36.7 (the lava floor and its spikes move); with the near plane back at 2, mc_underground's 7 and le_hell's 24 score the same.

## chocolate_fix34 (2026-12-13)

Our views at Chocolate DOOM-3-BFG's game times (2.05 s after the cfg's first wait, then every 1.017 s; before, a skipped cinematic and the waits after it put them up to 2 s later): 684 of 720 under 5 (684), mean 1.85 (1.88). cpu's 2 is the fade in after its opening camera, mid way in the reference: 7.1 -> 0.5; caverns1's 5, delta3's 11 and le_hell's 24 went under 5, comm1's 12, delta2a's 15, deltax's 5, hell1's 25 and phobos2's 2 over (delta2a's 15 is lit only by `mal_light_955`, a lamp following its neon buzz, whose start is random in Doom 3). A first run (`chocolate_fix33`, 667) shot enpro's and le_enpro1's first views in the white flash after their skipped cinematics: the demo step `WTF:` now waits for the fade when it is late.

## chocolate_fix35 (2026-12-13)

Every map's shot times measured (`tools/chocolate_timed.ps1`, `chocolate_timed/`): the first view's game time differs by map (1.7 s to 46.5 s; monorail and recycling1 wait out their cinematics), then a view a second. Those shots match `chocolate_fresh7`'s (median under 1.7 on every map), but ours at the measured times compare worse with `chocolate_fresh7` (678 under 5, mean 1.94) than at the fixed times of fix34 (684, 1.85), and no better with the timed run's own shots (mean 3.0): lamps and steam differ from run to run of Chocolate DOOM-3-BFG too, so its times don't pin them. The comparison keeps fix34's times; a map's `times.txt` is for looking at one view (hell1's 25: 5.6 -> 0.9 at its time). Shot six times 0.5 s apart: comm1's 12 switches between luma 35.6 and 11.5 (0.7 against the reference's 12.6 when dark), delta2a's 4 between 10 and 31 (0.5 at best), erebus3's 9 between 74 and 58 (3.6 at best): lamps. Four shots 0.7 s apart of twelve more: mars_city2's 11 (0.8 at best), le_underground2's 15 (0.5), phobos1's 15 (2.0), cpu's 10 (1.5), hellhole's 5 (2.3), phobos2's 7 (2.4) and mc_underground's 22 (5.4 then 14.4) change with time; mars_city1's 5 (the intro's state) and le_hell_post's 2 (its lava right after the load) are steady and explained above; erebus5's 5 (4.7), commoutside's 12 (4.8 to 5.0) and hell1's 13 (4.9 to 6.0, the lava seen from an eye a little apart) are at the edge. le_enpro1's 11 to 13 and 18 to 21: the map opens with the exit cinematic (`exitstartdelay` -> `enpro_exit_cam_a`...), whose fades (`trigger_fade_5` white at 27.3 s, `trigger_fade_9` black at 33.9 s here) Chocolate DOOM-3-BFG draws over its views, shot during the cinematic; in its timed run they are white at 28 and 29 s, as ours, in `chocolate_fresh7` some views earlier (18 is the black fade's start, 19 and 20 black). Ours skips the cinematic and shoots after it.

## chocolate_fix36 (2026-12-14)

Monsters open doors only in a frame they moved (idAI::AnimMove's `TouchTriggers` when the origin changed; env `CD3_DOOR_NEEDS_MOVE=0` the old way): commoutside's idle `monster_demon_imp_19` kept `da_func_door_26` open beside it, shut in Chocolate DOOM-3-BFG. 687 of 720 under 5 (684), 585 within 15% of the luma (578), mean 1.84 (1.85); commoutside's 12 5.6 -> 1.9, deltax's 5 and hell1's 25 under 5 too, none over.

## chocolate_fix37 (2026-12-14)

erebus5's 5 (its cave door, 48 units away, `light_52300` 26 units in front of it) has a dark vertical band of `_prelight_light_52300`, the precomputed volume drawn as it is: extruded again from the light (env `CD3_PRELIGHT_AS_IS=0`) the band goes, but the view is brighter than the reference (6.6), and over all views that is much worse: 668 of 720 under 5 (687), mean 2.22 (1.84), 19 views over 5 (delta1, comm1, le_exis1, phobos1's 6 1.8 -> 14.0), none under. Doom 3 BFG draws these volumes as they are too, with z-fail only when the eye is inside the volume (`R_ViewInsideShadowVolume`); CGE takes z-fail whenever the volume's box is near the view, which a volume that isn't watertight can show as streaks: a possible cause, not checked. Console `castshadows <entity> 0|1` switches one brush entity's or static model's shadows (the door and its frame cast none of the band). Checked since: the eye-to-light segment crosses `_prelight_light_52300`'s triangles an odd number of times, so the eye is inside the volume and Doom 3 BFG takes z-fail there too (its test: any near-cap triangle hit; every stored vertex has w 1); drawn with z-pass instead the band goes but the view is 6.6 off as rebuilt. So the z-fail choice isn't the difference; the band's cause is still open. Dumped and tested in Python: the eye is outside `_prelight_light_52300` (the segment to the light crosses none of its triangles) but inside `_prelight_light_52316` (one crossing, the wall at y 880: that far light's shadow), whose volume under z-fail makes the band; Doom 3 BFG takes z-fail there too. Z-pass for the volumes the eye is outside of, like Doom 3 BFG (`chocolate_fix38`): 685 under 5, mean 1.85, no gain; left out. The band shows only while `light_52316` casts (`r_shadowLights 1`: none, 2: the band): each precomputed volume is drawn once a frame in its own light's pass, so it is that light's shadow on the door (but `lightsat` says `light_52316` reaches the door with 0.22 and the shot is the same with it off: only `light_52300` lights the door, with both off it is black). Doom 3 BFG puts precomputed shadows on entities too (the door is a `func_door`), so why the reference's door has none of it is still open. So the band is `light_52316` casting taking `light_52300`'s light away, in the additive passes and with `r_shadowAdditive 0` alike, though CGE clears the stencil in each light's scissor and draws each precomputed volume only in its own light's pass: an engine side question for a RenderDoc capture of that frame's stencil passes (`O:renderdoc`). Ruled out since: the `noselfshadow` casters' second stencil step (env `CD3_NO_SELF_SHADOW=0`: the same band), a volume drawn in another light's pass (logged: each in its own), a stencil clear masked off (CGE never changes the stencil mask). A RenderDoc capture of the view (`F:\TMP\rdc\e5_frame1118.rdc`; `partcheck/sweep/rd_stencil.py` picks the stencil and color at two pixels after every draw): both the band's pixel (720, 450) and a lit one (1000, 450) get their color from one draw (event 4490), the band already dark there, and no later stencil or light pass changes either: the band is in that draw's lighting, not left by the stencil passes. Next: that draw's shader and lights.

Against both of Chocolate DOOM-3-BFG's runs (`python tools/dhewm3_compare.py either chocolate_fix36 chocolate_timed`: each view against `chocolate_fresh7` and against `chocolate_timed`'s shot of the same view, the closer counts): 700 of 720 views under 5 (687 against `chocolate_fresh7` alone). The two runs differ from each other by more than 5 at alphalabs4 4 and 5, admin 7, phobos1 16 and 19, deltax 2, phobos2 2, hellhole 6, monorail 22 and erebus5 5: Chocolate's own view isn't the same twice there (alphalabs4's 3 to 5 in `chocolate_fresh7` look about 6 degrees left of the asked yaw, `chocolate_timed`'s don't; ours turned 6 degrees left is 2.2 from `chocolate_fresh7`'s view 5), and ours is within 2.3 of the other run at alphalabs4 3 to 5, admin 7, phobos1 16 and 19, phobos2 2 and 3.6 at deltax 2. comm1's 12 is dark in both runs and in ours bright 6 shots of 20 over 5 s (`light_5189`, `lights/squarelight1_snd` with `light_flicker_110`): a flicker, our first shot on a bright moment. erebus5's 5 is 4.7 with its band and 8.6 without it (`r_shadowLights 1`): the band is not what keeps that view over 5. The 20 views left are the ones listed in the paragraphs above. delta2a's 15 is a flickering neon too: the near corridor is lit by `mal_light_833` (`light_neon_withhealth`, `loop_neonlight_buzz_05`, its amplitude table 188 to 233 of 255) and `mal_light_955` (`sound/lights/loop_neonlight_buzz_03.wav`, `s_looping 1`), whose table has 259 of its 540 entries (9 s) under 30: in ours the view is 15 (955 dark) or 35 (lit) by turns, and the shadow lights' order follows it (ranked by the strength at the eye: 955 drops out of the list while it is dark, which first looked like an order bug). Doom 3 BFG starts such a loop at `random.RandomInt(length)`, the random seeded by the sound clock at startup (`idSoundEmitterLocal::StartSound`), so both of Chocolate's shots lit is a chance of about one in four, and no fixed start point of ours can match it.

`chocolate_fix39` (md5 models' other stages under their `if` conditions and their GUI surfaces: admin's view 1, the elevator doors `admin_impdoors_1` now show their lock screen and green lamp like Chocolate's): 687 of 720 under 5 (687), 700 against either run (700), mean 1.834 (1.842), within 15% of the luma 584 (585); no view crossed 5 either way (erebus5's 13, +2.4, is 4.3 to 8.0 within a second in both builds). admin's 1 6.8 -> 6.6: its rest is light. phobos3's 16 (Chocolate flat green in both runs): the eye (area 90, the reactor room) looks through a gap out of the level, the center ray hits nothing, and ours draws the sky `textures/skies/commoutside` there; Chocolate's color (44, 52, 32 of 255) is the fog `light_6779` (`fogs/basicfog`, `_color 0.2 0.25 0.14`, its box holds the eye) at full strength, though its `shaderParm3` is 18000 (thin over the box's 1000 units): Doom 3 BFG fogs the empty space past the world fully, which we don't; neither the portal sky nor `r_skipFogLights` changes ours. A view of the void, not a place a player sees.

`chocolate_fix40` (the void inside a fog box is the fog's color, `CD3_FOG_VOID`): 690 of 720 under 5 (687), 702 against either run (700), mean 1.794 (1.834); under 5 now: recycling1 9 (17.6 -> 3.1), caverns2 3 (5.5 -> 3.2), phobos3 16 (7.2 -> 4.7: Chocolate's green is about 0.8 of the fog's color, ours the whole); enpro 17 29.4 -> 20.1; none went over 5.

`chocolate_fix41` (the void keeps the last frame and fogs blend over it, `CD3_VOID_HISTORY`, `CD3_VOID_RATE` 120): 694 of 720 under 5 (690), 708 against either run (702), mean 1.655 (1.794). Chocolate's site3 15 is its shot 14 (difference 0.0) and its enpro 17 its shot 16 under the fog: eyes out of the world, where Doom 3 BFG draws nothing and the last frame stays. Under 5 now: site3 15 (28.6 -> 2.0), enpro 17 (20.1 -> 0.6), le_enpro2 5 (21.7 -> 1.3) and 14 (14.4 -> 1.4), hellhole 6 (10.3 -> 3.3), comm1 19 (8.2 -> 3.9); over: comm1 17 (2.9 -> 5.0, a ceiling lamp that flickers: 4.4, 2.2, 3.0 a second apart) and delta3 11 (2.0 -> 5.5; 2.1, 2.3, 1.2 a second apart with and without the change).

`chocolate_fix43` (in noclip the view stays the player's during cinematics, idPlayer::CalculateRenderView; the comparison no longer skips cinematics and sets noclip after the first wait, like the cfgs; the void's fog rate 30 a game second, as our shots are now a game second apart like Chocolate's): 702 of 720 under 5 (694), 709 against either run (708), mean 1.343 (1.655). le_enpro1's views 12, 13 and 18 to 21 are Chocolate's fades to black and white (its opening cinematic runs on behind the noclip view): 80.8 / 84.2 / 6.1 / 7.8 / 6.5 / 9.8 -> 0.0 / 0.0 / 0.6 / 0.0 / 0.0 / 0.3; also comm1 17, delta3 11, mars_city1 5 under 5; hell1 25 2.4 -> 6.2 (a lamp lit at the new moment). Left at 5 or more against either run: 11 views.

`dhewm3_compare.py ours --times` (runs against `chocolate_timed`) waited for the cfg's first wait (15 s and more) before the first view, though Chocolate's timed first views come at 4 to 9 s: every timed comparison shot its views up to 11 s late. It now starts half a second before the first timed view. Of the views left over 5, admin 1 (7.0 at the timed run's exact time too) is lit by `tim_light_3215` / `3216`, bulbs on the joints of the articulated swing lamp `mre_env_swinglight_long_wbulbs_fixed_1` (`idAFEntity_Generic` on a swinging mover): its pose comes from the physics, so its shadows differ; mc_underground 7's `mre_light_16` is `squarelight_breakable` (4.3 to 7.1 a second apart); deltax 2 is red in both Chocolate runs at different game times (no influence, script or trigger found that does it).

More of the views left over 5 are lamps whose sound drives them, which Chocolate DOOM-3-BFG starts at a random point of the sound: delta2a 15's `mal_light_955` plays `loop_neonlight_buzz_03`, silent for 255 of its 540 amplitude steps (9 s), and comm1 12's `light_5189` (`light_flicker_110`) gives 0.7 to 9.0 over ten shots 0.3 s apart at the same view. Switching settings between shots of such a view (`r_useScissor`, `r_shadowLights`) seems to change it, but only the lamp's moment does. A re-shoot at `chocolate_timed`'s exact times (`chocolate_fix44t`, 669 of 720 under 5 against either run) is no better a measure: that run's first views are from other places or states (site3's is the "saving" screen, le_exis1's from elsewhere).

`chocolate_timed` was shot without shadows: a probe had left `r_skipShadows 1` in Chocolate's `D3BFGConfig.cfg`, which Doom 3 BFG keeps between runs. `chocolate_refs.ps1` and `chocolate_timed.ps1` now set `r_skipShadows`, `r_skipSpecular`, `r_skipBump`, `r_skipDiffuse`, `r_brightness` and `r_gamma` on the command line. The new timed run `chocolate_timed2` agrees with `chocolate_fresh7` (799 of 827 views under 5; the rest are other moments: fades, lamps). This port shot at its times (`chocolate_fix45t`): 699 of 720 under 5, 710 against either run. Of the views left, admin 7 (its secret door is lit only by `light_3654`, `breakable_light_flicker_off`), erebus3 9 (3.1 to 9.4 over five shots 0.5 s apart, `light_53540`), delta2a 15 and comm1 12 are sound lamps' moments; monorail 22 is a zombie's pose, which differs between Chocolate's own runs.

At `chocolate_timed2`'s times deltax 2 is 1.2: its red is an alarm lamp that comes and goes, red in ours at the same moment. phobos2 2 is `light_6527` / `light_6526` (`lights/square_strobe`: `blinktable2` at 6 Hz, on a quarter of the time): Chocolate's own runs of that view have its right wall at a brightness of 61 (`chocolate_ref`, `fresh7`, `timed2`) or 32 (`fresh5`, `fresh6`), ours 28, or 54 in a shot that catches the strobe.

## chocolate_fix46t: half a unit higher, three shots a view (2026-12-14)

Doom 3's `setviewpos` puts the eye 0.5 above the given height (`Cmd_SetViewpos_f` puts the feet at z - 67.75, then `idPlayer::Teleport` 0.25 up); ours took the cfg's eye minus 68, half a unit low: hundreds of views a few pixels off vertically, 40 pixels on a wall 14 units away (mc_underground 22 5.4 -> 2.7). Shot with `-Repeat 3` (each view three times 0.3 s apart, the closest scored; 24 views say `varies`, their own shots more than 3 apart): 711 of 720 under 5 at Chocolate's times, 716 against either run (699 / 710 before). Left: admin 7 (5.0; its shots 4.9 to 7.9, the breakable lamp), le_hell_post 2, le_underground2 15 (0.4 when shot alone with `tools/view_check.py`: something earlier in the run differs) and monorail 22 (the zombie commando's idle pose and place, 57 units from the eye).

## chocolate_fix47t: texture keywords in Doom 3's order (2026-12-14)

A stage's texture matrix keywords were composed the wrong way round: idMaterial::MultiplyTextureMatrix makes `matrix = old * new`, so a later keyword applies to the coordinates first. hell's lava (`translate time * -0.02` then `scale .35`) scrolled at 0.35 times its speed, and after 11 s its bright veins were elsewhere: le_hell_post 2 7.9 -> 1.0, 17 3.1 -> 1.3, 18 2.4 -> 0.9 (env `CD3_TEXOPS_ORDER=old` compares). `python tools/dhewm3_compare.py delta chocolate_fix46t chocolate_fix47t` lists 7 views worse by 1.5 or more; shot again with `tools/view_check.py` with both orders they are run to run spread (le_enpro1 19: 3.4 with the fix, 9.5 without; phobos1 14 0.4 / 0.3; mc_underground 7 is `lights/rotate`'s sweep, one keyword a stage). 711 of 720 under 5 (714 against either run). Tried and dropped: Doom 3's `canReachEntity` (a floor within 64 under the player and an AAS path) for le_underground2 15's sentry: the full run's view stays at 5.0, the sentry still in front of the camera.

## chocolate_fix48t: monsters idle as Doom 3's before and while dormant (2026-12-14)

monorail 22 (13.3) is the zombie commando 19 up close, waiting for its trigger: its head turned and swayed elsewhere. Three differences from Doom 3: it went dormant after one frame (Doom 3 thinks 6 game tics, 0.1 s, in which `state_Begin`'s `animState( "Torso_Idle" )` starts the idle; our first frames after a load are long), its idle's clock stopped while dormant (idAnimator plays from the anim's start time: woken later, Doom 3's is where its cycle would have been), and `playCustomCycle` of its empty `anim` key cleared its torso anim (Doom 3: "missing '' animation", the channel as it was). Now monorail 22 11.4, 23 5.2, phobos1 14 6.0 -> 0.4, cpu 2 4.2 -> 1.2, le_hell 23 3.0 -> 0.4, cpuboss 3 5.2 -> 3.5, le_underground2 15 4.9 -> 3.3. 709 of 720 under 5 (713 against either run): the worse ones are run to run spread (hell1 25 24.6 once, a fire in front of the eye: 2.9 in a second run of the map; commoutside 16 3.9 and le_underground2 9 5.3 shot alone, the latter `varies 1.2..5.4` before).

## chocolate_fix51t: shots at the reference's times to the frame (2026-12-14)

Our shots came 1 to 3 frames after Chocolate DOOM-3-BFG's times: the frame that passed a `WT:` time stepped past it, and the screenshot was the next frame's (le_enpro1 19, mid fade to white, 3 to 12 apart run to run). Within 0.5 s of a `WT:` time each step is now capped to what is left and the `S` after it shoots that frame (`TViewPlay.DemoTimeCap`); a view's other shots wait by the game's clock and end 0.55 s before the next view (late in mc_underground the eye is outside every area, frames take 0.45 s, and `W:0.3` pushed view 22 0.3 s late: 17.6 once). Shot times now match the reference's to the millisecond except after load stalls. 712 of 720 under 5, 718 against either run; le_enpro1 19 8.5 -> 2.7, phobos2 2 7.5 -> 1.3, enpro 12 4.6 -> 1.2. comm1 12 (12.2) is the sound-driven lamp, its sound started at a random point in each Chocolate run. mc_underground 7's `lights/rotate` (two stages, 1 and 1.6 turns a second): shot every 0.05 s over a second, its best is 3.9 (2.9 with the texture matrix mirrored, at 0.4 s off): its projection, not its time.

## chocolate_fix52t (2026-12-14)

`overrideAnim` done like Doom 3's (it was ignored). 706 of 713 views under 5 (705 in fix51t); phobos3 14 7.1 -> 1.8 and mc_underground 7 6.3 -> 4.3 vary with a random particle phase and a sound driven lamp. le_enpro1 19 (6.3) and cpu 10 vary between runs (alone: 1.2 and 2.7 for le_enpro1 19).

## chocolate_fix53t (2026-12-14)

Script threads waiting on movers catch up tic by tic in long frames (`MoverWaitTics`). le_underground2 15 5.1 -> 0.4. 704 of 713 under 5, 710 against either run: the views that got worse vary from run to run (deltax 5's lights ramp to `sys.random` values, 1.8 to 5.6 over earlier runs; mc_underground 7 and phobos3 14 a sound lamp and a random particle phase; le_enpro1 19 a fade). caverns2 1's `chocolate_timed2` shot is Chocolate's SAVING screen (`chocolate_fresh7` matches ours). monorail 22's commando stands where Chocolate's does (its `getOrigin` and `getAngles` through the console: cvars hold the `$` names) and plays the same idle; leg IK and the origin joint's offset are ruled out.

## chocolate_fix55t: monsters land on the floor; a crash fixed (2026-12-14)

monorail 22's commando wasn't posed differently: it stood 3 units above Doom 3's. Doom 3's monster physics drops a walking monster placed above the floor onto it (Chocolate's origin z 416.3, the map's 419); ours stayed at the map's height while it didn't walk. Found with console `joints` against Chocolate DOOM-3-BFG's `getJointPos` (a loose copy of `script/map_monorail.script` with a printing function, `+set fs_resourceLoadPriority 0`): the legs matched once our origin was 2.7 lower. Walking actors now land at their second thinking frame (up to 16 down; env `CD3_ACTOR_LANDS=0`): monorail 22 11.8 -> 4.3 (14 of monorail's monsters land 1 to 15 units). Also fixed: since fix52t, `becomeSolid`, `allowMovement` and the other events listed before `overrideAnim` ran its code, and `becomeSolid` (no arguments) crashed erebus2 on the way to view 8 (its views were missing from fix52t to fix54t). 712 of 720 under 5, 719 against either run (fix53t: 704 / 710 of 713). Worse by 1.5 or more against fix53t, each shot again alone: phobos3 16 4.7 with or without the landing (the random dust), comm1 17 0.9 to 1.7 (a red lamp), le_underground 2, deltax 2 and comm1 9 under 3. Left at 5 or more: mc_underground 7 (`lights/rotate`, 7.4 at best), comm1 12, le_underground2 9 (sound lamps started at random points), caverns2 1 (the reference's SAVING screen).

caverns2's timed reference was shot again (`chocolate_timed.ps1 -Maps caverns2 -OutDir chocolate_timed3`, copied into `chocolate_timed2/caverns2`; the old one in `chocolate_timed2_caverns2_saving`): the old view 1 was Chocolate's SAVING screen (its autosave at the start), the new run's shots are 4 s later and match `chocolate_fresh7` (view 1 0.0). Ours at the new times: caverns2 1 7.9 -> 0.1, 2 0.1.

`chocolate_fix56t` (with the eye outside every area, a fog box drawn only when a surface of its areas is in the view's frustum, and no fog over the frame kept over the void): caverns1 23 42.9 -> 0.2 (the eye in the void inside the fog box, looking away from the map: ours was flat fog color, Chocolate's shot is its view 22's frame; its `getviewpos` there says -2051 -1280 -219.5, outside every area here too), cpuboss 16 29.2 -> 0.5, erebus3 2 20.2 -> 0.4, but the second part was wrong: caverns1 21 0.3 -> 33.4, recycling1 23 0.5 -> 18.4, caverns2 9, cpu 14 and 15, erebus3 8 worse by 10 or more (with a surface in view Chocolate blends the fog over the void outside every area too). `delta`'s summary line missed them: read the views over 5. `chocolate_fix57t` (only the first part, `TDoom3Map.HideFogsWithoutSurfaces`, env `CD3_FOG_NEEDS_SURFACES=0`; the 8 maps with such views): caverns1 23 0.2, cpuboss 16 0.5, erebus3 2 0.4, the others as in fix55t (caverns1 21 0.3, cpu 14 0.4); over 5 there only erebus3 13, le_hell 31 and site3 9 (6.5 each, as before).

The views over 5 left after `chocolate_fix57t`, looked at: site3 9 (6.1 to 6.7 in every run) is an eye inside `func_elevator_1` (outside every area here; Doom 3 pushes the eye out of the model), le_hell 31 an eye in the void at the lava's height (shot alone 14.5: its lower half is the kept frame, in a full run view 30's), erebus3 13 an eye outside every area too; comm1 12, mc_underground 7 and le_underground2 9 are sound-driven lamps that start at a random point in Chocolate, le_enpro1 19 the opening cinematic's fade, phobos3 14 the dust's phase.

`chocolate_fix58t` (a fog light that is off, black, no longer draws its box's far faces, which show only over the void; its surfaces still get the black fog; env `CD3_BLACK_FOG_BOX=1` draws them): 773 of 780 shots under 5 (772 in the last good runs, fix57t's 8 maps and fix56t's others). erebus3 13 6.5 -> 0.7 (the eye inside the off `office_fog` and the lit `ancient_fog`: black blended over the void), erebus2 9 5.6 -> 3.3 shot alone with and without, le_enpro1 19 22.5 -> 0.5 (the fade's timing), comm1 17 3.6 -> 0.9; erebus3 7 0.9 -> 3.3 in the run is 0.8 shot alone, deltax 5 and 6 (2 -> 4) are its random alarm light ramps. Over 5: comm1 12, mc_underground 7, le_underground2 9 (lamps), phobos3 14 (dust), le_hell 31 and site3 9 (eyes outside every area), erebus2 9 (5.2).

phobos1 22 (ours luma 3, Chocolate 10.5 in both reference runs) is the terrain `func_static_5810` (`noDynamicInteractions 1`) lit by `light_5889` (`lights/xray02`, its `light_center` 1900 units away): our light facing test left out most of its rock. With no facing test anywhere (`chocolate_fix59t`, env `CD3_LIGHT_FACING=0`) it scored 1.0, but erebus5 13 and erebus6 2 got worse shot alone (2.4 -> 3.2, 2.3 -> 3.4). `chocolate_fix60t`: static model entities with `noDynamicInteractions` light their back faces (`D3NoLightFacing`, env `CD3_NODYN_FACING=1` tests them): phobos1 22 4.2 -> 1.0, cpu 10 2.9 -> 0.9, phobos4 6 2.3 -> 0.0, site3 9 6.5 -> 5.4, cpuboss 14 2.1 -> 1.3 shot alone; phobos1 17 2.4 in the run is 0.4 shot alone either way, le_enpro1 19 the fade (0.5 -> 11.0). Mean 0.948 -> 0.952 (the fade), 771 of 780 under 5.

`chocolate_fix61t`: erebus4 2 (ours luma 1.5, Chocolate 11.4) is the klaxon's orange spot sweeping the wall. Two causes: the bulb (a `func_rotating` bound to `klaxon1_origin`, which `rotateOnce`s 45 degrees) lost its spin, the binding setting its rotation every frame (now composed in the master's frame, `TD3Binding.SpinMover`, env `CD3_BOUND_SPIN=0`); and the spot sits on the bulb brush's face, so the brush's shadow volume covered the beam. Doom 3 BFG leaves triangles outside a light's frustum out of its shadow volumes (`r_cullDynamicShadowTriangles`); a caster whose box, placed in the world, is wholly outside a shadow light's volume now casts nothing for it (`TDoom3Map.ShadowCasterOutside`, env `CD3_CULL_OUTSIDE_CASTERS=0`). erebus4 2 3.9 -> 1.0, le_enpro1 19 11.0 -> 0.3 (the fade), cpuboss 14 2.8 -> 1.2. Worse by 1 or more: cpu 10 (2.9 shot alone with and without the rule), phobos1 8 (0.2 shot alone), deltax 5 to 7 (1.5 to 5.6 across the last ten runs: the floor under the `globalfadelight` lamps is 3.6 to 18.4 from run to run either way). 773 of 780 under 5, mean 0.952 -> 0.937.

The views over 5 after `chocolate_fix61t`, checked against Chocolate's own second run (`chocolate_fresh7` against `chocolate_timed2`): phobos3 14 6.6, site3 9 6.1, comm1 12 10.2, erebus2 9 4.0 differ that much between Chocolate's runs too, mc_underground 7 (0.9) and le_underground2 9 (1.3) don't. mc_underground 7's wall is lit only by `mre_light_16`, bound to `bone5` of `mre_env_swinglight_long_wbulbs_1` (an `idAFEntity_Generic` lamp on a chain) on `swinglight_mover`, which the script `sway`s. A loose copy of `script/map_mc_underground.script` printing the mover's and the light's angles in Chocolate showed: the mover swings +-60 degrees from game time 0 (ours 1.41 times that, from the call), the light only about +-27, lagging (ours turned rigidly with the mover). `chocolate_fix62t`: `sway` like idMover's extrapolation (env `CD3_SWAY_OLD=1`), lights that move lose their precomputed shadow volume (Doom 3 BFG's `lightHasMoved`, env `CD3_MOVED_PRELIGHT=1`), and bound `idAFEntity_Generic` figures hang from their master (`TD3Game.SpawnHangingFigures`, env `CD3_HANGING_AF=0`): mc_underground 7 9.4 -> 3.1, 21 2.0 -> 0.9, phobos1 17 2.4 -> 0.4, erebus2 9 5.2 -> 3.3. Worse in the run: delta1 11 1.8 -> 5.5 (1.0 shot alone four times, with and without the figures), le_exis1 9 and comm1 9 (0.6 to 2.5 shot alone with each switch). 773 of 780 under 5, mean 0.937 -> 0.928.

`chocolate_fix63t`: static model entities' surfaces that over 20 lights reach are split like the area surfaces (`TDoom3Map.CrowdedModelCopy`): hell1's rock `func_static_9706` had 26 lights and CGE draws a shape's first 24, so `light_3457` lit nothing (Chocolate DOOM-3-BFG shot with `r_skipBlendLights 1` showed its blend light adds what ours does and the lit pass was missing). delta1 11 5.5 -> 0.9, le_hell_post 7 3.6 -> 0.8, le_hell 13 3.0 -> 0.6, hell1 13 5.1 -> 3.7, le_hell 31 6.3 -> 4.9. Worse: phobos3 9 3.7 -> 5.2 (shot alone the same with and without the split: its rock walls now get all their lights, where Chocolate's have the shadows of lights past our 8 shadow lights), erebus2 9 and comm1 19 the same with and without it. 773 of 780 under 5, mean 0.928 -> 0.915.

`chocolate_fix64t`: additive blended area shapes add the frames Doom 3 BFG drew over the void since the void history's copy (`TDoom3Map.VoidAddShapes`, env `CD3_VOID_ADD=0`): comm1 19's door is the kept frame (picks there hit nothing; without the history 9.0), over which Chocolate's dust beam (`textures/sfx/outsidedustpass1`, blend add) adds every frame until white. comm1 19 5.1 -> 2.4, erebus2 9 5.1 -> 3.3, erebus3 7 2.6 -> 1.0, comm1 9 2.5 -> 1.0, delta2a 11 2.2 -> 1.0; worse erebus5 13 2.5 -> 3.5. 774 of 780 under 5, mean 0.915 -> 0.901. Over 5: comm1 12, phobos3 14, site3 9 (Chocolate's two runs differ as much), le_hell 31 (an eye outside every area), le_underground2 9 (`light_53565`'s brightness follows the flicker sound `xlight_flicker_115`, which Doom 3 BFG starts at a random point: 20 shots of ours 0.1 s apart score 1.1 to 5.9), phobos3 9 (its rocks' shadows from lights past our 8 shadow lights).

`chocolate_fix65t`: the shadow lights are ranked by their strength up to 1000 units ahead of the eye (5 directions at 64, 160, 320, 600, 1000; it was up to 320): phobos3's view 9 looks at walls 900 away whose lights `light_52583` / `light_52586` cast nothing (its precomputed volume of `light_52585` made no difference). phobos3 9 5.2 -> 3.1, 14 7.5 -> 4.3; erebus2 9 3.3 -> 5.1 (5.2 in fix62t, Chocolate's own runs 4.0 apart). Shadow lights per shot 3.68 -> 3.81, the shots' FPS 53.8 -> 55.8. 776 of 780 under 5, mean 0.901 -> 0.897.

The four views over 5 in `chocolate_fix65t`, against every Chocolate DOOM-3-BFG run kept here (`chocolate*/<map>/shot<n>.tga` scored against `chocolate_timed2`): le_underground2 9 0.0 to 7.8 (its luma 19.3 to 37.8 in 11 runs: `light_53565` follows the flicker sound `xlight_flicker_115`, which Doom 3 BFG starts at a random point, idSoundEmitterLocal::StartSound's `random.RandomInt( length )`, the generator seeded with `Sys_Milliseconds`), comm1 12 0.0 to 16.5 (mostly 10.2), site3 9 5.8 to 21.9, erebus2 9 1.0 to 4.4 (ours 3.3 shot alone, 5.1 in the run: `light_52509`, `lights/squarelight_breakable` driven by its sound `light_broken_03`, dim at that moment in ours, lit in the reference). None can be matched by a fixed start point.

Ours (`chocolate_fix65t`) against each of the 11 Chocolate runs: comm1 12 0.4 to 0.6 against 7 of them (the reference `chocolate_timed2` is one of four bright runs, 10.5 to 12.5), le_underground2 9 0.4 to 5.2, erebus2 9 1.0 to 6.5, site3 9 7.2 to 19.4 (a wall of fire and smoke particles: Chocolate's runs 5.8 to 21.9 from each other; ours shot alone 5.8).

`chocolate_fix66t`: no soft particles on Doom 3 BFG's look (it has no `softeningRadius`; dhewm3 has them). site3 9 was ours 7.2 or more against all 11 Chocolate runs: Chocolate shot at that view with `r_skipParticles 1` showed its particles add 99 of the red channel's 153, ours 51 (the frame without particles 54 against 46); the fire `hh_fire1` faded where it met its walls. site3 9 7.0 -> 4.3, phobos1 8 1.8 -> 0.2, le_exis1 9 2.1 -> 0.7. Worse in the run, each shot again alone: comm1 17 3.6 (0.9 alone without soft particles), erebus3 7 3.0 (1.1 alone), le_enpro1 19 0.2 -> 17.6 (a fade from white: 4.2 alone, 10.3 alone with soft particles; the score follows the frame's timing). 775 of 780 under 5; mean 0.897 -> 0.923, 0.898 -> 0.902 without le_enpro1 19.

`chocolate_fix67t`: events a long frame made late count from their own moment (the camera chained after one that ended, a relay's `delay`, a fade). le_enpro1 19's white fade (`enpro_exit_cam_g`'s end, then `trigger_relay_357` 7.5 s later) came 0 to 0.2 s late as the screenshots' frames fell: 17.6 -> 3.5; comm1 17 3.6 -> 1.7, erebus3 7 3.0 -> 1.1, erebus2 9 5.1 -> 3.2. Worse: phobos3 14 5.2 -> 7.2, deltax 6 2.6 -> 3.9. 776 of 780 under 5, mean 0.923 -> 0.900.

The views over 5 in `chocolate_fix67t`: comm1 12 12.2 (ours 0.4 to 0.6 against 7 of the 11 Chocolate runs), le_underground2 9 5.3 (a lamp driven by a randomly started sound), phobos3 14 7.2 (ours 1.4 to 1.9 against 6 runs: a moving machine fills the middle of the view and stands somewhere else in each Chocolate run, its timed runs 31.6 and 51.4 bright at the same game time), le_hell 31 5.0 (an eye under the lava, outside every area: the lower half is view 30's kept frame, the same shapes as Chocolate's; Chocolate's is brighter along the lava's edge; `view_check.py` scores it 12.9 alone because its earlier view's frame isn't the run's).

`chocolate_fix68t`: additive particles add over the void like the map's additive surfaces. le_hell 31 5.0 -> 2.5, 30 3.1 -> 1.8, 11 3.7 -> 2.4, deltax 5, 6, 7 3.3 / 3.9 / 2.9 -> 1.8 / 1.6 / 1.3, monorail 25 2.6 -> 1.6. Worse: erebus2 9 3.2 -> 5.1, comm1 17 1.7 -> 3.6, erebus3 7 1.1 -> 3.1, phobos1 8 0.2 -> 1.8, le_exis1 9 1.0 -> 2.4 (the views that swung the other way in fix66t and fix67t). 776 of 780 under 5, mean 0.900 -> 0.899.

The 4 views over 5 in `chocolate_fix68t`, with the other 10 kept Chocolate runs scored against the reference `chocolate_timed2` and ours against each of the 11: comm1 12 12.2 (Chocolate's runs mostly 10.2, 0.0 to 16.5; ours 0.4 against 7 runs), phobos3 14 7.3 (Chocolate's runs 6.6 to 20.0, none closer; ours 1.1 to 1.5 against 6 runs), le_underground2 9 5.5 (Chocolate's 0.0 to 7.8; ours 0.4 to 1.1 against 4), erebus2 9 5.1 (Chocolate's 1.0 to 4.4; ours 1.0 to 1.6 against 3). Each is as close to some Chocolate run as Chocolate's runs are to each other.

`chocolate_fix69t`: on Doom 3 BFG data a map started directly doesn't fire its `devmap` relay (BFG fires it only after its `devmap` command, Chocolate's references use `map`): delta4 2 3.8 -> 1.6 (the play testing weapons float in view). 776 of 780 under 5, mean 0.899 -> 0.892. `chocolate_fix70t`: a camera started through the pending firings counts from its event's moment too, rounded up to Doom 3's next tic (in fix69t `enpro_exit_cam_d` ended 0.23 s late and the rest of the chain with it, le_enpro1 19 9.6): the white fade starts at 26.90 s in every run, view 19 6.0. Chocolate's own runs show that view black (3), before the fade (7), in it (2) or white (1): its fade starts 26.93 s in the reference, 27.24 in `chocolate_timed`, after 27.23 in a probe. deltax 2, 5, 6, 7 came out bright together in this run (4.6 to 7.0; 1.1 to 1.9 before): shot again, ours varies from 2.9 to 7.0 at view 5 with or without the change (luma 23.8 to 34.7), Chocolate's runs from 0.9 to 6.9 against the reference (luma 4 to 29). 773 of 780 under 5, mean 0.911.

fix70t's views over 5 against each Chocolate run: deltax 5 2.4 and deltax 6 2.7 against `chocolate_ref` (a bright run like ours; its lamps follow their sounds, which play on the sound device's clock, not the game's, so both games vary between runs: our luma there 23.8 to 34.7, Chocolate's 4 to 29); le_enpro1 19 6.0 against the reference, 21.7 or more against the rest (their fade not started or done). Doom 3 BFG's tics are `FRAME_TO_MSEC( framenum )` at 60 a second and a relay's delay is `PostEventSec( delay )` (idTrigger_Multi::Event_Trigger), as ours: the 0.034 s (2 tics) between our fade's start and the reference's is not explained by the code; Chocolate's own fade starts 0.3 s apart between runs.

`chocolate_fix71t`: the highlight's light direction made at the vertexes and interpolated, like Doom 3 BFG's `interaction.vertex` (a shape's first 12 lights). 176 views better, 25 worse; erebus5 5 4.2 -> 1.6, delta3 7 4.0 -> 1.5, commoutside 16 3.9 -> 0.1, mars_city1 6 2.7 -> 0.6, admin 14 2.7 -> 0.8, deltax 2, 5, 6, 7 -> 1.0, 2.9, 2.5, 1.8. Worse in the run, shot again alone with and without: hell 10 2.2 / 2.1, erebus3 9 1.0 / 2.4, erebus4 2 0.9 / 1.0. 774 of 780 under 5, mean 0.911 -> 0.758.

`chocolate_fix72t`: vertex blended materials' second set shadowed light by light (CGE change AN): phobos3's rock walls (`no_sharprockblend`) were lit through the shadows of `light_52585` / `light_52586`. phobos3 9 3.0 -> 0.3, erebus4 2 3.9 -> 0.9, cpu 10 2.9 -> 0.8, erebus2 9 4.9 -> 3.1, hell 10 6.9 -> 5.5, le_exis1 8 2.9 -> 1.6. Worse in the run, shot again alone: phobos3 16 10.1 -> 0.4 and phobos2 2 7.3 -> 1.2 (the same with `CD3_LAYER2_SHADOWS=0`: void frames kept from the run's previous view), enpro 17 6.8 -> 0.6, phobos3 17 5.2 -> 2.4, phobos3 14 flickers (1.4 to 8.2 between shots, either way). 770 of 780 under 5 in the run, mean 0.758 -> 0.795 (the flukes).

`chocolate_fix73t`: translucent surfaces of a spectrum without a light of it left out (commoutside 29 3.2 -> 0.8; the opaque ones too in that run, cpu 10 0.8 -> 2.9: they are drawn again since, 0.8). 776 of 780 under 5, mean 0.721 (fix72t's flukes gone: phobos3 16 0.4, phobos2 2 1.2, enpro 17 0.6, erebus3 9 0.9). Over 5: comm1 12 (a flickering lamp), le_enpro1 19 (a fade caught mid way), le_underground2 9 (`light_53565`, flickering with its sound: Chocolate's start point is random), phobos3 14 (flickers, 1.4 to 8.2 between shots).

`chocolate_fix74t`: `maskcolor` stages of plain images weigh the `gl_dst_alpha` stages after them, from the image's plain version on BFG data (hell's lava rocks glowed all over: hell1 13 4.0 -> 2.5, hell1 17 2.1 -> 0.3, erebus3 7 3.2 -> 1.0, cpuboss 13 / 14 2.5 -> 1.2 / 1.3). 776 of 780 under 5, mean 0.729 (0.721): the views worse in the run shot again with and without the change were the same or better with it (erebus5 13 2.7 -> 1.7, deltax 6 3.6 -> 2.5, comm1 9 2.5 -> 0.9); le_enpro1 19 (17.6) is its fade caught at another moment.

`chocolate_fix75t` (env `CD3_REF_LAG=0.0333`: our shots a 30th of a second before Chocolate's times): le_enpro1 19's white fade 6.0 -> 0.1 (ours 77% white at 27.283 s, Chocolate's 70%: Chocolate ran at 30 FPS and its fade starts on its frame, a 1/60 s tic later than ours), but mean 0.729 -> 0.724 only, and views with script lights switched on at their time got worse (phobos2 2 1.2 -> 7.4, enpro 12 1.0 -> 4.5, site3 13 0.2 -> 3.0, shot again): Chocolate's shots aren't a frame late in general. The lag stays off.

`chocolate_fix76t`: blend lights picked by each shape's own box, not its entity's (le_hell_post 23 3.9 -> 0.2, 9 1.5 -> 0.2, hellhole 6 3.0 -> 2.5). 776 of 780 under 5, mean 0.729 -> 0.701. Over 5: comm1 12 (its lamp follows its sound), le_enpro1 19 (the fade), monorail 22 (varies 4.6 to 8.5), phobos3 14 (flickers).

A second timed Chocolate run of the maps with views over 2.5 (`chocolate_timed3`: comm1, le_enpro1, monorail, phobos3, cpuboss, erebus2, le_underground2; its lamps that follow their sounds start at other points, Chocolate seeds them from the clock, `idSoundSystemLocal::Init`), ours shot again at its times (`chocolate_fix76t3`): le_enpro1 19 6.0 -> 0.4, phobos3 14 6.9 -> 1.4, le_underground2 9 4.9 -> 0.4, cpuboss 3 3.2 -> 1.0, erebus2 9 3.5 -> 0.8, comm1 12 11.8 -> 4.3, monorail 22 6.0 -> 4.2 (other views of that run are off: frozen frames, comm1's mean 9.8). Against the closer of the two runs all 780 views are under 5, mean 0.655.

`chocolate_fix77t`: projected lights centered on their target like Doom 3's R_SetLightProject (a `light_up` leaning along `light_target` moved the image: commoutside's fan `light_3966` by 3.4% of its width, found by comparing that light alone in both, console `r_singleLight`). Mean 0.701 -> 0.699; commoutside 28 2.4 -> 1.2, monorail 22 6.0 -> 4.3, delta5 7 1.9 -> 0.4, phobos1 8 1.8 -> 0.2. The views that came out worse score the same with `CD3_LIGHT_CENTER_TARGET=0` when shot again (cpu 10 3.0 / 2.9, commoutside 22 2.7 / 2.4, hell1 25 2.6 / 2.4): run-to-run spread. Over 5: comm1 12, le_enpro1 19, le_underground2 9 (5.0), phobos3 14 (all sound or flicker lamps, see above).

phobos3 14 (7.5): with every map light off (`r_singleLight none`) the room is still lit by the lights the lost souls' script spawns (`monster_flying_forgotten_*_light`, radius 300); Chocolate's brightest light there (index 420, from `r_showLights 1`) is one of them. Where the lost souls fly differs between runs in both games (their AI's random numbers): not matchable by one shot.

Sound-driven lamps checked on average: admin 7 (`light_3654`, `breakable_light_flicker_off`) and deltax 5 (`light_5389`, `light_flicker108.wav`) are lit mostly by them. deltax's alone (`r_singleLight`; Chocolate's index 301 found by shape, the map order is off there), 20 shots over 4 s: Chocolate 7.0 to 9.7 (mean 8.33), ours 7.5 to 10.2 (9.0), with about 5 of each from what glows by itself: the lamp adds 3.2 in both. Only the phase differs (Chocolate's random start).

`chocolate_fix78t`: a skin's material names lose their extension like Doom 3's (monorail's door skin `a_smalldoor_04`). Mean 0.699 -> 0.699, 777 of 780 under 5; monorail 21 3.3 -> 0.5, 18 2.9 -> 0.4. The views that came out worse score the same without the fix when shot again (`CD3_SKIN_EXT=1`: comm1 17 0.8 / 0.8, phobos1 2 0.6 / 0.9, deltax 6 2.8 / 3.5). Over 5: comm1 12, le_enpro1 19, le_underground2 9 (5.3).

fix79t (heat haze read late, CGE change AO): mean 0.699, delta2a 12 2.3 -> 0.6 (its door window's nameplate and glass smudges). The views that came out worse (phobos3 16 and 17, erebus3 7, phobos1 8, site3 13, delta2a 11) score the same shot again with and without the change (`CD3_HAZE_LATE=0`): noise.

fix80t (an entity holding the eye casts through the port's own shadow volumes): commoutside 26 2.3 -> 1.6 (the eye inside an ammo pickup shadowed the outdoor light's whole rectangle). The run's worse views (mc_underground 13, erebus3 9, phobos2 5, phobos1 17, le_hell 23) score the same shot again with `CD3_EYE_INSIDE_OWN=0`: noise.

fix82t (fog after the translucent surfaces, CGE change AO): mean 0.732 -> 0.690, 774 of 780 under 5. caverns1 2 2.2 -> 1.7 (its door window's glass darkened the fog of the room behind it), mc_underground 13 8.4 -> 1.9, erebus3 9 6.5 -> 1.0. A first run (fix81t) took the surfaces' depth from `castle_ProjectionMatrix`, 11% too far: caverns1 9 and 10 got brighter than both; the depth now comes from the fog face's own. The worse views shot again with `CD3_FOG_SCREEN=0`: phobos3 16 4.7 / 4.7, delta2a 11 0.8 / 1.0, phobos2 8 2.2 / 1.6, site3 9 5.1 / 4.2 (its fire flickers), phobos3 14 7.8 / 5.1 (the new fog is closer to Chocolate's brightness in all 12 parts of the frame; the lost souls move).

fix83t (md5 meshes draw glass-like materials: commoutside's rover windshield): mean 0.690 -> 0.732, from views that vary between runs: mc_underground 22 23.0 (0.1 in fix82t; shot again with `CD3_MD5_GLASS=0` it scores 13.0, then 0.1), deltax 5 (the same brightness on and off, its lamps flicker), comm1 17 (1.9 shot again), erebus3 9 (0.9 / 0.9). commoutside 22 2.0 -> 1.8.

fix84t (open md5 meshes cast from their own triangles, not joint boxes): mean 0.732 -> 0.687, 775 of 780 under 5; commoutside's rover gets its lit hood and its floor shadow as in Chocolate. The worse views shot again with `CD3_MD5_OPEN_CASTERS=0`: site3 13 0.2 / 0.2, erebus3 7 3.1 / 3.1, phobos1 15 0.8 / 0.8, phobos1 9 1.4 / 1.2, comm1 9 2.5 / 0.9 but 0.8 and 2.5 again with them on (a lamp). Also: an md5 glass mesh's replaced texture coordinates are kept for the tangents (`FKeptTexCoords`; a map reload crashed on commoutside).

mc_underground 22 (0.1 to 23 from run to run) is the frame the shot lands on: `fly_around2_light` circles `fly_around2_main` 295 units out at 100 degrees a second (`map_mc_underground::rotary`, started after `setup_objects` waits on four movers), about 9 units a tic. A probe of Chocolate DOOM-3-BFG (a loose `script/map_mc_underground.script` with a function printing `sys.getTime()` and `$fly_around2_main.getAngles()`, `+set fs_resourceLoadPriority 0 +set logFile 2`, console `script map_mc_underground::probe_rot()`; the output in `base/qconsole.log`) puts its rotation's start at 4.083 s, ours at 4.047: the same clock within two tics.

fix85t: each map's first view was shot late (the demo runs a command a frame, 7 steps before the first `WTF:`; 0.5 s at hell1's 15 FPS): up to 1.12 s on 15 of 47 maps (deltax, monorail 0.74, mars_city2 0.56; hell1's 0.11 s lightning flash, `storm2table`, missed). `dhewm3_compare.py ours` now starts them 1.5 s before (Chocolate DOOM-3-BFG's cfg puts the eye there 60 frames before its shot): every view 1 on its time, mean 0.723 -> 0.714 (827 views with the view 1s, which a byte order mark had kept out of the scratch comparison), hell1 1 4.0 -> 3.1. Open there: Chocolate's flash leaves the foreground path dark. The flash is `light_3238` (Chocolate's `r_singleLight 214`; `lights/cloudscroll3`, a vertical band image, `storm2table[ time * .1 ]`): alone at a flash (13.6 s) it lights the high rock walls in Chocolate but not the skull gate's path and stairs (`hell_hub*.lwo`, `stairs.lwo`), where ours lights them. Ruled out against Chocolate's source: the BFG map's `noshadows 1` (the 2004 map had 0), no `_prelight_light_3238` in the `.bproc`, the point light's box projection and default falloff (`R_ComputePointLightProjectionMatrix`, `tr.defaultPointLight`), its origin with `light_center` (z -1208), its areas (pushed into the tree, not flowed), the entity culling (`R_AddSingleModel`) and the per-triangle facing (`R_CalcInteractionFacing`: the up-facing path faces the light); no `noDynamicInteractions` in hell1. admin 1 (5.2) is flicker: Chocolate's own door luma 13.5, 80.6 and 104.7 in three runs (a broken swinging lamp), ours 44.6.

`chocolate_fix87t` (2026-12-16): our own shadow volumes for an eye inside an entity's box up to 1024 across (was 256), and the map threads' `sys.waitFrame` turns per 1/60 s tic. Mean 0.714 as before, 817 of 827 views under 5 (814). delta1 18 is inside the reactor's outer ring (1003 across): CGE's depth fail volume blackened half the view, luma 3.3 -> 6.2 (Chocolate 9.2). A 4096 limit (`chocolate_fix86t`) took in monorail's 1216 long column trim `xian_func_static_32`, whose own volumes lit view 4's corridor (0.4 -> 3.4, 13 0.1 -> 3.3). The views worse by 1 or more re-shot at their old scores with both switches on and off (erebus3 9 1.0, enpro 12 1.0); mc_underground 22 is the swinging light's frame.

Correction: `partcheck/sweep/cmp.py` prints the old run's mean, then the new one's; `chocolate_fix87t`'s mean was 0.740 (fix85t 0.714), not unchanged: mc_underground 22 alone (0.1 -> 19.0, a swinging light's frame: 4.6 to 22.8 in re-shoots of one build). `chocolate_fix89t` (2026-12-16): the comparison demo's setup and first `setviewpos` in one frame, a frame drawn offscreen before the first jump when minimized, and the view turning with a ridden mover's yaw: mean 0.710, 819 of 827 views under 5 (fix85t 814). erebus5 1 10.9 -> 0.7, erebus1 1 8.0 -> 2.0, le_hell_post 1 11.3 -> 4.4 (each the frame kept under the void: the opening cinematic's, the boat's turned view). Worse views re-shot within their range with each switch on and off (deltax 2 0.4 to 3.9, erebus2 9, erebus3 9, enpro 12).

`chocolate_fix90t` (2026-12-16): the demo's time cap also holds the steps before a `WT:` / `WTF:` (a `setviewpos` frame at an eye that draws every area took 0.5 s and passed the time). mc_underground 22 16.5 -> 1.5 (its shot at 29.300, Chocolate's moment, not 29.422: `fly_around2_light` circles at 100 degrees a second), erebus3 9 6.3 -> 1.0, enpro 12 4.5 -> 1.0. Mean 0.710 as fix89t. The worse views re-shot in their earlier ranges (delta1 11 2.4 / 3.0, comm1 17 0.7 / 1.9, deltax 5 2.1 / 2.3).

le_enpro1 19 (6.0): the shot is at Chocolate's moment (27.283); the white fade (`trigger_fade_5`, 7.5 s after camera `enpro_exit_cam_g` ends through `trigger_relay_357`) is 0.765 of the way in ours, 0.699 in Chocolate's, measured against the unfaded view at 26.85 (idPlayerView::Fade is linear in `realClientTime`): Chocolate's started about 26.933, two 1/60 s tics after ours (26.90). The cameras before it (a, b, c, d, g) each end on a tic; a probe with `g_debugCinematic 1` printed only `enpro_exit_cam_a`'s start (frame 91, 1.517 s; ours 1.51), not the later cameras', so where the two tics come from isn't known.

fix91t (mean 0.710 -> 0.663, 820 of 827 views under 5, 41 better and 11 worse by 0.5 or more): a light's `nospecular` key is ignored on BFG data, as Doom 3 BFG's renderer does (it reads the key into renderLight_t and never uses it). phobos3 14 5.2 -> 1.1, deltax 5 5.5 -> 1.6, deltax 6 4.5 -> 1.4, alphalabs2 1 3.4 -> 0.7, cpu 10 2.9 -> 0.4, le_exis2 2 3.0 -> 1.6. The worse ones are noise: site3 13 0.2 with and without the key; erebus2 9 (broken flickering lamps, none with the key, Chocolate's two runs 4.0 apart) 2.9 / 4.9 and 5.4 / 2.7 in two re-shoots with and without it.

fix92t (mean 0.663 -> 0.657, 822 of 827 under 5): lamps whose sound shader has a lead-in follow the lead-in then the loop, as Doom 3 BFG plays them, instead of one of the two files at random: delta1 11 6.9 -> 0.9, comm1 17 5.1 -> 0.5, erebus2 9 5.3 -> 1.0, mc_underground 8 2.0 -> 0.3. Worse: phobos3 14 1.1 -> 5.4 (its pulsing `lights/xray02` and the lost souls' lights, 5.2 in fix90t); alphalabs2 1 and hell1 18 re-shot 0.7 / 0.7 and 0.8 / 1.2 with and without the change (noise).

Lamp-sound views after fix92t: le_underground2 9's `light_53565` follows `light_flicker115.idwav`, whose amplitude table is 255 in 44% of its 1/60 s steps and about 175 elsewhere; Doom 3 BFG starts a plain loop at a random point (`soundSystemLocal.random`, seeded from `Sys_Milliseconds` at the sound system's start), and both Chocolate shots landed on 255 where our fixed point gives 0.69. admin 7 matches Chocolate at a probe 10 s in (mean luma 21.7 against 21.6) and differs at 13.4 s, where its neon lamps' loops (`light_neon_buzz_04`, a random start too) decide it.

fix93t (not kept): moveables dropped to their support at the map's start like idMoveable::Spawn's DropToFloor (unless `nodrop`). cpuboss 4 2.4 -> 0.7 (its boxes floated over their shelves), but le_enpro2 3 0.7 -> 4.7: there our boxes fell lower than Chocolate's, whose sweep of the clip model (idPhysics_RigidBody::DropToFloorAndRest, 128 down) stops on the shelf's own clip; the mean went 0.657 -> 0.667. Doing it needs the drop to sweep the moveable's clip box against the same collision as Doom 3 (the shelf models' clip), not our settling physics.

fix94t: the drop again, as Doom 3 does it: one sweep of the box down 128 at a time onto the world, other moveables and clip only brush entities (le_enpro2's shelves are `full_clip` brushes of a `func_static` with no surface, which our rays didn't see: the boxes fell through). le_enpro2 3 0.7 -> 0.5, cpuboss 4 2.4 -> 0.7, alphalabs2 1 3.0 -> 0.7; 713 of 720 views of the 2004 maps under 5 against 715 and the mean 0.657 -> 0.671, but every view that got worse scores the same with the drop off when shot again (phobos3 16 4.7 both, erebus3 9 1.0 both, mc_underground 8 0.7 both, phobos1 17 0.3 on and 2.0 off): noise.

fix95t: cameras end on Doom 3 BFG's tic. Its game clock is whole milliseconds (`FRAME_TO_MSEC`: floor(tic * 1000 / 60)) and idCameraAnim::GetViewParms stops at the first tic whose integer `(time - starttime) * frameRate / 1000` reaches the last frame; over le_enpro1's exit chain (169, 61, 88, 70 and 41 frames at 24 a second from tic 90) that ends a tic after our exact sums, so `trigger_relay_357`'s 7.5 s and the white fade came early: view 19 6.0 -> 3.2 (twice each way). 713 of 720 under 5, the mean 0.671 -> 0.680; mc_underground 22's 11.0 is a late shot (0.1 on and off, shot again), deltax 5 and phobos3 14 the views that vary from run to run, phobos3 16 6.4 -> 0.4 the same.

phobos2 5 (4.9 to 6.5 shot again): the right wall is lit by `light_6045` alone (mean luma 47.9 of that part of the view, `r_singleLight light_6043` 3.3), a `lights/newalphagrate3b_snd` lamp whose strength follows its sound: started at a random point in each Chocolate run, like comm1 12's. Not a difference to fix; neither is the shadow light count (`r_shadowLights 16` casts the same 4 there).

fix96t: `sys.random` is Doom 3's idRandom seeded with 0 at the map's start (Doom 3 BFG's `random.SetSeed( 0 )` in idGameLocal::InitFromNewMap): the two Chocolate runs agree at deltax's views (1.2 at view 5) because its random light ramps repeat. 716 of 720 under 5 (713), mean 0.680 -> 0.655; deltax 5 6.4 -> 1.9, 2 1.3 -> 0.7. deltax 6 is an eye outside the map: the frame kept from view 5's place, whose lights ramp, shows (a single `view_check.py` shot of it keeps the map start's frame instead: shoot the map in order). The worse views shot again score the same either way (alphalabs2 1 0.7 / 0.8 both, admin 11 0.7 both; phobos3 16 flips between runs).

le_underground2 9 shot in Chocolate DOOM-3-BFG three more times (its reference script): two runs equal to `chocolate_timed2`, the third 4.1 from them; our fix96t shot is 4.7 from the first two and 0.6 from the third, so the lamp sound's random start makes the difference here too. With comm1 12, phobos3 14 and admin 1 (Chocolate's two reference runs differ there by 10.2, 6.6 and 4.0), all four views still at 5 or more are such lamps.

Views where we differ more than Chocolate DOOM-3-BFG's two runs differ from each other (`chocolate_timed2` against `chocolate_fresh7`): le_hell_post 1, comm1 8, site3 9 and monorail 22 are within Chocolate's own spread (7.8, 6.1, 6.1, 12.0). The largest excesses, phobos3 16 (Chocolate 0.0 apart, ours 0.4 to 6.4 from run to run) and hell1 27 (0.4, ours 3.0 to 3.5), are eyes outside every area: the fog boxes blended over the frame kept from before the jump, and with a minimized window ours is copied only when a screenshot renders, so which frame is kept (and how many fog frames lie over it) follows the shot schedule. Shooting them with a visible window is the next step there, not a renderer change.

fix97t (not kept): an offscreen frame at every `setviewpos` of a minimized window, so the frame kept for the void is the one just before the jump, as with a visible window (`view_check.py` with env `CD3_VIEW_VISIBLE=1`: phobos3 16 0.4 and 0.9 visible, 4.7 minimized; shot with views 15 and 16 the change gave 0.7). In the full run phobos3 16 6.1 and enpro 17 0.6 -> 3.3, the mean 0.655 -> 0.658: the full run's frames before a jump aren't the ones `view_check.py` sees, so it was left out. hell1 27 is 3.0 with a visible window too: not the window.

fix98t: with the eye outside every area a fog box shows when brush entities or merged static models touching it are in view, not only its areas' surfaces (Doom 3 BFG's interactions include entities): hell1 27 3.5 -> 0.9 (hell1 alone in order: 3.5 off, 0.9 on); the other 115 views outside every area within 0.5. Mean 0.655 -> 0.691 from one view: hell1 25 0.9 -> 33.2, an eye in area 16, where the fog test doesn't run (hell1 alone: 2.0 on, 1.1 off; `view_check.py` 1.4 on, 2.3 off); its three shots were all lit orange in that run only.

fix99t: the frame after a demo's `O:` or `S` step steps one 1/60 s tic in timed runs (env `CD3_DEMO_HARNESS_CAP=0` off). hell1 ran at 2 to 4 FPS: each of those frames stepped 0.25 to 0.5 s, a view of 3 shots took 1.5 s against Chocolate's 1, and its views were shot later and later (view 25 9.3 s late in fix96t, 12.8 in fix98t: the 33.2); now every view is within 0.05 s (hell1 alone: mean 0.59 -> 0.49). 716 of 720 under 5, mean 0.691 -> 0.635 (fix96t 0.655): hell1 25 33.2 -> 1.0, phobos3 16 4.8 -> 0.4, alphalabs2 1 3.0 -> 0.8. cpu 10 0.4 -> 2.4 shot again: 0.2 with the cap, 2.4 without.

Chocolate DOOM-3-BFG shot three more times at comm1 12, phobos3 14 and admin 1: ours is 0.1 / 0.2 from two of comm1 12's five runs and within 1.5 of four of phobos3 14's; admin 1 was 3.3 or more from all five. Its elevator doors are lit by `tim_light_3216`, a bulb on `mre_env_swinglight_long_wbulbs_fixed_1`, whose `bone1` is `fixed` to the world and whose mover `swinglight_mover` the map's script sways 20 degrees every 1.6 s: our hanging figure pinned only the anchor, the pivot itself, so the lamp hung still. fix100t holds the fixed body in the mover's frame (env `CD3_HANGING_FIXED=0` off): admin 1 5.2 -> 2.9, its shots now vary like Chocolate's runs (2.1 to 2.4 from three of them); mean 0.635 -> 0.632, 716 of 720 under 5. admin 7 shot again: 3.2 to 3.7 on, 3.2 off (Chocolate's runs 1.5 apart).

phobos2 5 the same way: Chocolate's five runs 0.7 to 8.3 apart, our fix100t shot 1.6, 2.0 and 2.5 from three of them (6.1 from `chocolate_timed2`, which scores it): the sound driven lamp `light_6045`. So the views still at 5 or more (comm1 12, phobos3 14, le_underground2 9, phobos2 5) each match one or more of Chocolate's own runs.

mc_underground 7 (3.1; Chocolate's runs 0.9 apart): the upper left wall is 25% too bright (ours 82.6, Chocolate 65 to 68), lit by `mre_light_16`, a bulb on the swinging lamp `mre_env_swinglight_long_wbulbs_1`. Its level (`sound * Parm0`, a steady 0.47 to 0.49) is Doom 3 BFG's own amplitude table; shot every 0.1 s over 2 s the view stays 2.6 to 2.9, so the swing's phase alone doesn't explain it. A probe in Chocolate (a loose `script/map_mc_underground.script` with `sys.println( ... $mre_light_16.getAngles() ... )`, `probe_lamp.cfg` in its `base/`, run with `+set fs_resourceLoadPriority 0 +set logFile 2`) shows the bulb rolling about 31 degrees each way, a 2 s period with a faster swing in it, where ours hangs still: the mover rolls 60 degrees inside the top joint's 60 degree cone, so only the joints' friction (0.5 each, idAFConstraint friction) turns the chain. Two leads, both tried and left out: `af/*.af` write `coneLimit` / `pyramidLimit`, which `Doom3AF` doesn't read (it reads `cone` / `pyramid`), so no figure has its limits (reading them changes every ragdoll: check deaths first); a drag of each body toward its rest place in the master's frame (friction times 0.02 to 0.3 a step) never followed Chocolate's motion (rms 18 to 28 degrees against its roll; hanging still 19).

fix101t (cone and pyramid limits half each way, a hanging figure's cone on its whole chain, its joints near rigid and damped): mean 0.632 -> 0.629, 717 of 720 under 5 (716). mc_underground 7 3.1 -> 1.2 and 8 2.0 -> 0.3, the lamp now swinging about 28 degrees each way with its mover (Chocolate's probe: 31). Worse: hell1 17 3.0 and cpu 10 2.4, both the same with the change off (`view_check.py`: hell1 17 0.4 either way; cpu 10 10.3 either way, its door still shut when the view is shot alone, open after the views before it). erebus6's run stopped at its pause menu after 40 shots (the window lost its focus?) and was shot again alone.

le_hell_post 1 (4.4 to 4.7): our brick wall left of the black box is brighter than Chocolate's; only `light_54570` reaches it (`pick`): a plain `lights/biground1` light, `noshadows 1`, rotated 32 degrees with a `light_center` of (-326, -149, -144), which we already turn by the rotation; Doom 3 BFG floods only lights with a precomputed shadow through portals (RenderWorld_defs.cpp), like us. Not found yet. site3 9 (4.5 to 4.9) is fire particles.

After fix101t: `python tools/dhewm3_compare.py either chocolate_fix101t chocolate_fresh7` gives all 720 views under 5 against one of the two reference runs (717 against `chocolate_timed2` alone; an earlier count of 718 passed `chocolate_timed2` as the second run by mistake). The three over 5 against `timed2` alone are comm1 12, phobos3 14 and le_underground2 9. Shot alone (`view_check.py --repeat 3`) both match `chocolate_fresh7`: comm1 12 0.1 (`chocolate_timed2` 11.7), phobos3 14 1.1 to 1.2 (`timed2` 6.1 to 6.9); Chocolate DOOM-3-BFG's own runs differ there by up to 10.6 and 8.3 (five runs each, flickering lamps). le_hell_post 1: transposing point lights' rotation makes it worse (4.4 -> 5.3), so the rotation is right, and its shine point `origin + axis * lightCenter` (RenderWorld_defs.cpp, idMat3::operator* with the rows as the axes) is ours too; idLight's spawn reads no other key of it (`falloff`, `nodiffuse`: nothing); Chocolate's `r_skipSpecular` is saved in `D3BFGConfig.cfg` by a `+set` too, set it back to 0 after a probe.

fix102t (after the corpse gibs, the damage group events and the mesh hit zones): mean 0.629 -> 0.642, 716 of 720 under 5 against `chocolate_timed2`, 719 against either run. Its worse views re-shot alone are run to run variation, not the changes: mc_underground 22 7.1 -> 0.1 three times; phobos1 17's first shot flips between 0.3 and 2.4 from run to run with `CD3_HIT_JOINT` 0 or 1 alike (the order of its random spark effects); alphalabs2 1 3.0 and phobos1 17 2.3 with the changes off too. le_underground2 9 (5.3 against `timed2`, 3.9 against `fresh7`): a close wall by a door lit by one lamp only, `light_53565` (`lights/squareishlight_snd`, its brightness the sound's amplitude), whose looping sound Doom 3 BFG starts at a random point each run, so its brightness at the shot can't be matched. Shown with env `CD3_SOUND_RANDOM_START=0` (the sounds from their start): the three shots 0.3 s apart score 3.3, 4.9, 5.3 against `timed2` and 1.9 to 3.9 against `fresh7`, the lamp's phase alone moving it by 2.

`chocolate_fix104t` (spline movers along the curve's length, shots hitting drawn meshes, the remaining script events): mean 0.642 -> 0.634, 716 of 720 views under 5 against `chocolate_timed2`, all 720 against either run. Better: mc_underground 22 7.1 -> 0.1, phobos3 14 7.6 -> 2.9, alphalabs2 1 3.0 -> 0.7, le_hell_post 1 4.6 -> 3.8 (the spline). Worse, shot alone: comm1 8 5.5 (alone 4.4), site3 13 2.8 (1.7), phobos2 5 6.6 (5.6; 6.6 with every one of the changes off too, and 4.6 to 5.8 in fix90t..fix102t: it varies between runs).

`chocolate_fix105t` (2026-12-17, after 0.23.0: triggers swept along a frame's move and spawned by skill, `trigger_facing`, `func_shoot_projectile`, map lights' `setShader`): mean 0.634 -> 0.622, 718 of 720 views under 5 against `chocolate_timed2`, all 720 against either run; 15 better and 10 worse by 0.4 or more. Better: comm1 8 5.5 -> 2.8, cpu 10 2.4 -> 0.2, phobos1 17 2.3 -> 0.3, phobos2 5 6.6 -> 4.9. The worst, alphalabs2 1 0.7 -> 3.0, is 0.7 shot alone (its three shots 0.3 s apart vary 0.7 to 3.2: a flickering lamp). The two over 5 are lit by sound-driven lamps: comm1 12 (11.8, `light_5189 squarelight1_snd`) and le_underground2 9 (5.3, its only light `light_53565 lights/squareishlight_snd`; 3.6 to 4.0 against `chocolate_fresh7`).
