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

# Turning a camera on, off or round kept Android's main thread waiting for it, so the whole app stood still: until the
# first picture when it went on, until the camera had closed when it went off (and for good when another app had taken
# it). Now it opens while the app goes on, and closes on a thread of its own. The app hears that it's off once it has
# closed, so that it doesn't open the next one before (many phones can't have two), or after 2 s if it still hasn't.
CAMERA = {
    'GetUserMediaImpl.java': [(
        '''        cameraEventsHandler.waitForCameraOpen();
''',
        '',
    ), (
        '''    void removeVideoCapturer(String id) {
''',
        '''    void removeVideoCapturer(String id) {
        removeVideoCapturer(id, () -> {});
    }

    /** {@code closed} runs on the main thread, once: when the camera has closed, or after 2 seconds if it hasn't. */
    void removeVideoCapturer(String id, Runnable closed) {
        VideoCapturerInfoEx info = mVideoCapturers.get(id);
        boolean shared = false;
        for (VideoCapturerInfoEx other : mVideoCapturers.values()) {
            shared |= id.equals(other.primaryTrackId);
        }
        // A shared screen, or a camera that another track goes on using: nothing to wait for.
        if (info == null || info.cameraEventsHandler == null || shared) {
            removeWithoutWaiting(id);
            closed.run();
            return;
        }
        mVideoCapturers.remove(id);
        SurfaceTextureHelper helper = mSurfaceTextureHelpers.remove(id);
        Handler main = new Handler(Looper.getMainLooper());
        Runnable once = new Runnable() {
            private boolean ran;

            @Override
            public void run() {
                if (!ran) closed.run();
                ran = true;
            }
        };
        main.postDelayed(once, 2000);
        new Thread(() -> {
            try {
                try {
                    info.capturer.stopCapture();
                    info.cameraEventsHandler.waitForCameraClosed();
                } finally {
                    info.capturer.dispose();
                    if (helper != null) {
                        helper.stopListening();
                        helper.dispose();
                    }
                }
            } catch (InterruptedException | RuntimeException e) {
                Log.e(TAG, "removeVideoCapturer() Failed to stop video capturer", e);
            }
            main.post(once);
        }, "CameraClose").start();
    }

    private void removeWithoutWaiting(String id) {
''',
    )],
    'CameraEventsHandler.java': [(
        '''    private CameraState state = CameraState.NEW;
''',
        '''    private volatile CameraState state = CameraState.NEW;
''',
    ), (
        '''        while (state != CameraState.CLOSED && state != CameraState.ERROR) {
''',
        '''        // A camera that never opened, or that another app took, may not say that it has closed.
        for (int waited = 0; state != CameraState.CLOSED
                && waited < (state == CameraState.ERROR || state == CameraState.DISCONNECTED ? 500 : 5000); waited++) {
''',
    )],
    'MethodCallHandlerImpl.java': [(
        '''        trackDispose(trackId);
        result.success(null);
''',
        '''        trackDispose(trackId, () -> result.success(null));
''',
    ), (
        '''  public void trackDispose(final String trackId) {
    LocalTrack track;
    synchronized (localTracks) {
      track = localTracks.get(trackId);
    }
    if (track == null) {
      Log.d(TAG, "trackDispose() track is null");
      return;
    }
    removeTrackForRendererById(trackId);
    track.setEnabled(false);
    if (track instanceof LocalVideoTrack) {
      getUserMediaImpl.removeVideoCapturer(trackId);
    }
    synchronized (localTracks) {
      localTracks.remove(trackId);
    }
  }
''',
        '''  public void trackDispose(final String trackId, final Runnable disposed) {
    LocalTrack track;
    synchronized (localTracks) {
      track = localTracks.remove(trackId);
    }
    if (track == null) {
      Log.d(TAG, "trackDispose() track is null");
      disposed.run();
      return;
    }
    removeTrackForRendererById(trackId);
    track.setEnabled(false);
    if (track instanceof LocalVideoTrack) {
      getUserMediaImpl.removeVideoCapturer(trackId, disposed);
    } else {
      disposed.run();
    }
  }
''',
    )],
}

# The app hears that a camera is on with its first picture, as it did while the main thread waited for that. One that
# couldn't start (another app has it, say) or gives no picture within 10 s is switched off again and the app told so:
# it used to show it as on, with nothing to see. Without CAMERA it still works, but the main thread waits again.
FIRST_PICTURE = {
    'GetUserMediaImpl.java': [(
        '''        result.success(successResult.toMap());
    }

    private boolean isFacing = true;
''',
        '''        VideoCapturerInfoEx opening = null;
        for (VideoTrack track : mediaStream.videoTracks) opening = mVideoCapturers.get(track.id());
        if (opening == null || opening.cameraEventsHandler == null) {
            result.success(successResult.toMap()); // no camera, or one that another track has on already
            return;
        }
        VideoCapturerInfoEx info = opening;
        CameraEventsHandler camera = info.cameraEventsHandler;
        Handler main = new Handler(Looper.getMainLooper());
        main.post(new Runnable() {
            private int asked = 0;

            @Override
            public void run() {
                if (camera.hasPicture()) {
                    result.success(successResult.toMap());
                } else if (camera.hasFailed() || !mVideoCapturers.containsValue(info) || ++asked > 1000) {
                    try {
                        stateProvider.streamDispose(streamId); // takes the camera down first
                    } catch (RuntimeException e) {
                        Log.e(TAG, "getUserMedia(): error in streamDispose", e);
                    }
                    resultError("getUserMedia", "The camera could not start", result);
                } else {
                    main.postDelayed(this, 10);
                }
            }
        });
    }

    private boolean isFacing = true;
''',
    )],
    'CameraEventsHandler.java': [(
        '''    public void waitForCameraOpen() {
''',
        '''    public boolean hasPicture() {
        return state == CameraState.OPENED;
    }

    // Not CLOSED: the library closes a camera that didn't start at the first try, and tries twice more. It says that
    // it failed only after the last one (and CLOSED straight after that).
    private volatile boolean failed = false;

    public boolean hasFailed() {
        return failed;
    }

    public void waitForCameraOpen() {
''',
    ), (
        '''        state = CameraState.ERROR;
''',
        '''        state = CameraState.ERROR;
        failed = true;
''',
    ), (
        '''        state = CameraState.DISCONNECTED;
''',
        '''        state = CameraState.DISCONNECTED;
        failed = true;
''',
    )],
    'StateProvider.java': [(
        '''  boolean putLocalStream(String streamId, MediaStream stream);
''',
        '''  boolean putLocalStream(String streamId, MediaStream stream);

  void streamDispose(String streamId);
''',
    )],
}

FIXES = {'shared screen': SHARED_SCREEN, 'camera': CAMERA, 'first picture': FIRST_PICTURE}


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
