# Flat World (side project)

A walkable copy of Denis's flat in Godot 4.5. You play as Denis. There are no game mechanics: you walk around, sit, lie down, open things, and pet the three cats. It doubles as a test of a scripted Blender to Godot pipeline. It lives in `flat/` and is kept apart from the worldai framework code.

So far it covers the main room (dining table, sofa, armchair, desk, balcony door with two cat trees), the kitchen corner (counter with sink and tap, fridge, shelf) and the hallway (shoe rack, dresser with mirror, three closed doors). The bedrooms and bathroom are not built yet.

## Run it

1. Install [Godot 4.5](https://godotengine.org/download) (the standard build, not .NET).
2. Open `flat/godot/project.godot` in Godot. The first time you open it, Godot imports the `.glb` assets, which takes a few seconds.
3. Press F5.

| Key | What it does |
| --- | --- |
| WASD / arrows | walk. Hold Shift to run |
| Mouse | look around. Click to capture the mouse, Esc to release it, or hold the right button |
| Wheel | zoom |
| V | switch between first and third person |
| E, R, F | the actions shown at the bottom of the screen when you are near something |
| 1 to 5 | free poses: wave, stretch, think, dance, sit on the floor |
| H | show or hide the help |

To leave a pose, move or press E.

## What you can do

| Object | Actions | Pose |
| --- | --- | --- |
| Sofa | sit, lie down, slouch | Sit, Lie, SitRelaxed |
| Armchair, dining chairs, office chair | sit | SitRelaxed, Sit |
| Dining table | sit on the nearest chair, lean on the table | Sit, Lean |
| Laptop (on the desk) | use it (sit and type), open or close the lid, turn the desk lamp on or off | SitType |
| Fridge | open or close both doors (with a light inside), look inside | Reach |
| Kitchen tap | turn the water on or off, wash your hands | Wash |
| Hallway mirror | look in the mirror (it really reflects), wave at yourself | Mirror, Wave |
| Balcony door | open or close both sashes (you can then step out onto the balcony), look outside | Lean |
| Treadmill | walk on it | Walk |
| Doors | knock | |
| Cats | pet. Crouches for a cat on the floor, reaches up for a cat on a shelf | Pet, Reach |

There are three cats: black with a blue collar, tuxedo with a red collar, and a tabby with a pink collar. They wander around and hop onto their favourite spots (both cat trees, the sofa, the armchair, the desk, the counter, the dresser, the top of the fridge), where they loaf, sleep, sprawl or sit. If you pet one it sits, rubs its head and purrs. If you sit or lie down where a cat is napping, it gets up and leaves.

## Changing the layout

Everything is placed from `godot/layout.json`, in metres. Walls, door and window openings, floors (oak, terrazzo, balcony tile), furniture positions and rotations, and cat names and colours all live there. Edit the file and press F5 again. You don't need to change any code. Comments at the top of the file explain the coordinates.

## How it is built

```
flat/
  blender/build_assets.py   # every 3D asset, made procedurally with Blender's Python API
  godot/
    assets/*.glb            # output of the Blender script (committed, so Blender is not needed to play)
    layout.json             # the floor plan
    scripts/                # main, world_builder, player, cat, interactable, mirror, hud, tour
    shaders/                # floors, sofa stripes and tapestry, tabby fur, mirror, water, screens, night city
```

To rebuild the assets you need Blender 4.2 or later, or just `pip install bpy` (5.3 on Python 3.13 was used here):

```sh
python flat/blender/build_assets.py              # all assets
python flat/blender/build_assets.py denis cat    # some of them
blender -b -P flat/blender/build_assets.py -- sofa
```

Re-open the Godot project afterwards so it reimports them.

To produce the screenshot tour without playing (it is also a smoke test):

```sh
cd flat/godot
godot --headless --import
godot --path . --resolution 1280x720 -- --tour --out=/tmp/shots
```

This needs a display. On a headless Linux box, wrap the command in `xvfb-run`. Forward+ works there with Mesa's lavapipe (`mesa-vulkan-drivers`), otherwise add `--rendering-driver opengl3`.

### Characters and poses

Denis and the cats have smooth skins made by blending balls and ellipsoids (Blender metaballs) into one surface per body part group: torso with head, each limb, tail, hair, beard. Each vertex is weighted to the nearest bones, so elbows, knees and the cat's spine bend softly. Small details (eyes, ears, whiskers, collar) are rigid parts on the head bone. Every bone points straight up, so bone rotations read like plain joint angles ("thigh -90 degrees forward, knee +90"). Each pose is a few keyframes in the Blender script, exported as a glTF animation through NLA tracks. Godot loops them on an AnimationPlayer. Denis has 19 animations: Idle, Walk, Run, Sit, SitRelaxed, SitType, Lie, LieSide, Mirror, Reach, Wash, Pet, Lean, Open, Wave, Stretch, SitFloor, Think, Dance. The cat has 7: Idle, Walk, Sit, Loaf, Sleep, Sprawl, Petted.

Interactions work through anchors. Each object defines where Denis should stand or sit and which way he should face. He glides there, plays the pose, and an action can toggle a door, lid, tap or light along the way. Animated parts (fridge doors, laptop lid, balcony sashes, tap) are named pivot empties authored in Blender. Cat napping spots are empties named `CatSpot_*`, so a new piece of furniture gets cat spots just by adding empties in Blender.

## Pipeline findings

**Good**
- Blender runs fully headless from pip (`bpy`), with no GUI and no install. One Python file rebuilds every asset in about 20 seconds. Each change is a code diff, which suits an AI editing the scene.
- The glTF hand-off was clean. Node names, pivots, materials and animations all arrive in Godot intact. NLA tracks map to named animations.
- Godot 4.5 imports from the command line (`--import`), runs with no display under Xvfb, and the Forward+ renderer works on a CPU Vulkan driver. That made a scripted screenshot tour possible, so every change could be checked visually without a GPU.
- Building the flat from a JSON floor plan keeps fitting it to photos cheap: move numbers, rerun.

**Weak**
- Likeness from photos is limited when everything is built from code. The characters are stylised, not realistic. The room layout, colours and furniture read correctly. Faces, fabrics and the cats' exact markings do not. Real likeness would need hand modelling, photogrammetry or an image-to-3D model for the hero assets (Denis, the cats, the sofa covers).
- There is no IK, so hands and feet only approximately touch surfaces, and poses are tuned by eye against screenshots.
- Room dimensions here are estimated from the photos, so expect errors of 20 to 50 cm (see below).
- Interactions are scripted anchors, not physics. Nothing can be picked up or knocked over yet.

Building it in JavaScript (three.js) was not needed. Godot and Blender both scripted well enough on their own.

## Guesses that need checking

These came from the photos and are the first things to correct in `layout.json`:
- Main room: 3.7 m wide and 6.6 m from the balcony to the kitchen and fridge wall. Ceiling 2.8 m.
- Kitchen: a 2.45 m counter in a recess on the left, about 0.65 m deep. The fridge stands against the far wall, between the shelf and the hallway opening.
- Hallway: 1.4 m wide and 2.8 m long, with the dresser and mirror at its end. Your room's door and the bathroom door are on the right, the other bedroom is on the left.
- The black desk with the monitor and laptops sits by the balcony in the main room. If it is really in your room, it moves once that room is built.
- The cats are called "Black cat", "Tuxedo cat" and "Tabby cat" until their real names are known.
