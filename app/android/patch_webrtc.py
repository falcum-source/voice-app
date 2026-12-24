#!/usr/bin/env python3
"""Fixes flutter_webrtc's Android code for every Android build. Run in app/ after `flutter pub get` (build.yml does).

Each fix below can be taken out on its own. The plugin's own file is kept next to the changed one (.java.orig) and is
always what a fix starts from, so running this twice, or without a fix that was there before, comes out right, also in
the package cache of an earlier build. `--undo` only puts the plugin's own files back (for an older release's app).

A text that isn't there exactly once stops the build: flutter_webrtc has changed, so see whether the fix is still
needed, and right, before changing the text here.
"""
import json
import os
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse

# A shared screen's capture thread and its graphics memory were never given back: the plugin notes them down for a
# camera only, and gives back what it noted. Every share left one of each until the app closed.
SHARED_SCREEN = {
    'GetUserMediaImpl.java': [(
        '''        mVideoCapturers.put(trackId, info);

        displayTrack = ''',
        '''        mVideoCapturers.put(trackId, info);
        mSurfaceTextureHelpers.put(trackId, surfaceTextureHelper);

        displayTrack = ''',
    )],
}

FIXES = {'shared screen': SHARED_SCREEN}


def stop(message):
    print(f'::error::app/android/patch_webrtc.py: {message}')
    sys.exit(1)


def plugin():
    packages = json.loads(Path('.dart_tool/package_config.json').read_text())['packages']
    for package in packages:
        if package['name'] == 'flutter_webrtc':
            return Path(unquote(urlparse(package['rootUri']).path))
    stop('flutter_webrtc is not among the packages')


def write(path, text):
    # In one go, so that a build stopped halfway leaves no half file in the package cache.
    part = path.with_name(path.name + '.part')
    part.write_bytes(text)
    os.replace(part, path)


def main():
    root = plugin() / 'android/src/main/java/com/cloudwebrtc/webrtc'
    for original in sorted(root.glob('*.java.orig')):
        write(original.with_suffix(''), original.read_bytes())
    if '--undo' in sys.argv:
        return
    changed = {}
    for name, files in FIXES.items():
        for file, changes in files.items():
            if file not in changed:
                if not (root / file).is_file():
                    stop(f'{name}: flutter_webrtc has no {file}')
                changed[file] = (root / file).read_bytes()
            for old, new in changes:
                found = changed[file].count(old.encode())
                if found != 1:
                    stop(f'{name}: a text to change is {found} times in {file}, not once:\n{old}')
                changed[file] = changed[file].replace(old.encode(), new.encode())
    # Only once all of it fits.
    for file, text in changed.items():
        original = root / (file + '.orig')
        if not original.exists():
            write(original, (root / file).read_bytes())
        write(root / file, text)
    print(f'flutter_webrtc for Android: {", ".join(FIXES)}')


main()
