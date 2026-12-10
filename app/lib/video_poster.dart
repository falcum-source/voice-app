// A video's first frame, made on this device before the video goes to an end-to-end encrypted chat: the server
// can't read the video there, so it can't make the picture the chat shows before it's played (see api.dart's
// uploadPicture). A JPEG at most [posterSide] on its long side; null where it can't be made.
export 'video_poster_stub.dart'
    if (dart.library.io) 'video_poster_io.dart'
    if (dart.library.js_interop) 'video_poster_web.dart';
