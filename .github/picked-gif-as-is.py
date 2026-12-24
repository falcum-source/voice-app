"""A GIF picked from the phone's photos comes to the app just as it is, as it does on the website and on Windows.
The iPhone's image_picker unpacks all of its frames at once to write a new GIF, even when nothing needs to be made
smaller: 4 bytes for each pixel of each frame, 470 MB for 100 frames of 1080 x 1080. That new one also shows every frame
as long as the first and never stops playing. Android's makes a GIF smaller as if it were a photo: only its first frame
was left, as a still picture. The app has its own limits for how big a GIF may be, and crops one frame by frame
(moving_picture.dart).
Run in app/ after `flutter pub get`: picked-gif-as-is.py ios (or android). If the add-on's code has changed, it says so
and leaves it as it is."""
import json
import pathlib
import sys
import urllib.parse

# The add-on, its file, the text there and what it becomes.
patches = {
    'ios': ('image_picker_ios', 'ios/image_picker_ios/Sources/image_picker_ios/ImagePickerPhotoAssetUtil.swift', '''\
      let gifInfo = ImagePickerImageUtil.scaledGIFImage(
        originalImageData, maxWidth: maxWidth, maxHeight: maxHeight)
      return saveImage(withMetaData: metaData, gifInfo: gifInfo, suffix: suffix)
''', '''\
      return createFile(originalImageData, atPath: temporaryFilePath(suffix))
'''),
    'android': ('image_picker_android', 'android/src/main/java/io/flutter/plugins/imagepicker/ImageResizer.java', '''\
    boolean shouldScale = maxWidth != null || maxHeight != null || imageQuality < 100;
''', '''\
    BitmapFactory.Options kind = new BitmapFactory.Options();
    kind.inJustDecodeBounds = true;
    decodeFile(imagePath, kind);
    boolean shouldScale =
        !"image/gif".equals(kind.outMimeType)
            && (maxWidth != null || maxHeight != null || imageQuality < 100);
'''),
}

package, file, old, new = patches[sys.argv[1]]
source = None
for p in json.load(open('.dart_tool/package_config.json'))['packages']:
    if p['name'] == package:
        source = pathlib.Path(urllib.parse.unquote(urllib.parse.urlparse(p['rootUri']).path), file)
text = source.read_text() if source and source.is_file() else ''
if text.count(old) == 1:
    source.write_text(text.replace(old, new))
    print('Patched', source)
elif text.count(new) != 1:
    print(f"::warning::{package}'s code for a GIF has changed: not patched (see .github/picked-gif-as-is.py).")
