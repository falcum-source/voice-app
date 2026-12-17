# Destinova Follow Host

The host needs the updated Destinova server and app, plus desktop Chrome or Edge. Friends only need Watch Together.

1. Extract the ZIP. Open chrome://extensions or edge://extensions, turn on Developer mode, select Load unpacked and choose the folder containing manifest.json.
2. Join a voice call and open Watch together · YouTube in that browser. Reopen the player if it was open before installation.
3. Select Follow Host · Open YouTube. Keep the Destinova player tab open. In the new tab, choose a video. Until you load a video, another participant can still become host.
4. Ask friends to open Watch together in the same call. They may need to click Join playback.
5. Play, pause, seek or choose another video in the linked tab. Autoplay and Shorts can also share the next video automatically. Use a separate tab for private viewing.
6. Select Stop sharing in the linked tab or on the watch page to end the party. Closing the linked tab also ends sharing.

The extension runs on the production and test Destinova watch pages. It uses browser navigation events to track the paired tabs across page loads and injects its playback reader only in the linked www.youtube.com tab. Chrome may show a browsing history permission warning. The extension stores tab and document identifiers in browser session storage. Only video IDs, positions, speeds and playback state go to the watch page. Search terms, full URLs and browsing history are not sent to Destinova.

Playback depends on YouTube allowing embedding for each viewer. Ads, local restrictions, autoplay settings, buffering and live streams without DVR can affect sync. YouTube layout changes can affect video detection.
