#!/bin/bash
# Makes the painted pictures of the COM banners again and puts them in the app. See README.md.
#   ./make.sh [pixels per unit, 3 for the app, 1.5 for a quick look] [samples]
set -e
here=$(cd "$(dirname "$0")" && pwd)
work=${WORK:-$here/.work}
size=${1:-3} samples=${2:-40}
mkdir -p "$work"
cd "$work"
export PYTHONPATH=$here
# The fireside comes last: the forest is outside its windows and the cabin hangs over its mantel.
for scene in bridge spring camp lake village santa clearing cabin hearth; do
  python "$here/scene_$scene.py" "$size" "$samples"
  python "$here/paint_$scene.py"
done
python "$here/scene_sleigh.py" deer
python "$here/scene_sleigh.py" sleigh
python "$here/paint_sleigh.py"
python "$here/flames.py"
if [ "$size" = 3 ]; then
  python "$here/export.py" "$here/../../app/assets/com_banners" "$here/../../app/lib/ui/com_banners_christmas.dart"
fi
