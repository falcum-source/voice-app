# The painted COM banners

The pictures in `app/assets/com_banners/`: the five Christmas ones (`app/lib/ui/com_banners_christmas.dart`), Rope Bridge,
Hot Spring, Starry Camp and Aurora Lake (`com_banners_painted.dart`), all drawn and animated with
`com_banners_pictures.dart`.

Each scene is built and lit in 3D with Blender's Python module, then gets its sky and is painted over with brush
strokes that follow the shapes. Every picture is painted twice by the same strokes, with its lamps low and with them up:
the app adds the difference on top, so windows, lanterns and the fire can flicker.

- `scene_*.py`: what stands where (`kit.py`: houses, firs, land, lanterns; `bl.py`: Blender itself).
- `trees.py`: the full spruces of the newer ones, cliffs, grass, and ground laid in heights (`Grove`).
- `paint_*.py`: sky, haze, colours and paint (`sky.py`, `brush.py`, `finish.py`).
- `scene_sleigh.py`, `paint_sleigh.py`, `flames.py`: the reindeer, the sleigh and the fire, frame by frame.
- `export.py`: into the app as WebP, with the places of the lights.

Everything counts in units of the banner: 1040 wide, 150 high, what the picture is about at 602.

```bash
python3 -m venv venv && . venv/bin/activate
pip install bpy==5.3.1 numpy scipy numba opencv-python-headless pillow OpenEXR
./make.sh 1.5   # a quick look, in .work/
./make.sh       # full size, about twenty minutes, into the app
```
