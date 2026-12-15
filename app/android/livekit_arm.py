"""Run from app/ after flutter pub get, then build Android with --no-pub.

LiveKit 2.15 constructs a native stream manager even when just warming up a
Room. On armeabi-v7a livekit_ffi 0.16 passes the registry as a 32-bit pointer
where Rust expects a 64-bit handle (SIGSEGV at liblivekit_ffi.so+0xc6530).
Use the SDK's Dart implementation and its matching wire protocol there.
Remove once the upstream bindings support 32-bit handles correctly.
"""
import json
from pathlib import Path
import shutil
from urllib.parse import unquote, urlparse


config = Path('.dart_tool/package_config.json')
packages = json.loads(config.read_text())
sdk = next(p for p in packages['packages'] if p['name'] == 'livekit_client')
source = Path(unquote(urlparse(sdk['rootUri']).path))
if source.name != 'livekit_client-2.15.0':
    raise SystemExit('Recheck the LiveKit ARM workaround against the resolved SDK.')

# Keep the Pub cache intact. A normal flutter pub get restores the original mapping.
local = config.parent / 'android_livekit'
shutil.copytree(source, local, dirs_exist_ok=True)


def replace(file, old, new):
    path = local / 'lib/src' / file
    text = path.read_text()
    if text.count(old) != 1:
        raise SystemExit(f'LiveKit changed in {file}. Recheck the ARM workaround.')
    path.write_text(text.replace(old, new))


capabilities = 'types/client_capability.dart'
replace(capabilities, "import 'package:flutter/foundation.dart' show kIsWeb;",
        "import 'dart:ffi' show IntPtr, sizeOf;")
replace(capabilities, 'static const List<ClientCapability> advertised = kIsWeb',
        '''static bool get useDartStreams => sizeOf<IntPtr>() == 4;

  static List<ClientCapability> get advertised => useDartStreams''')

streams = 'data_stream/data_streams_native.dart'
replace(streams, "import 'data_streams.dart';",
        """import '../types/client_capability.dart';
import 'data_streams.dart';
import 'data_streams_web.dart' show WebDataStreams;""")
replace(streams, '=> NativeDataStreams(room);',
        '=> ClientCapability.useDartStreams ? WebDataStreams(room) : NativeDataStreams(room);')

# Both signaling paths use this option. Never advertise inline or compressed
# packets to peers when receiving with the v1 implementation.
replace('options.dart', "import 'types/other.dart';",
        "import 'types/client_capability.dart';\nimport 'types/other.dart';")
replace('options.dart', 'final ClientProtocolVersion clientProtocolVersion;',
        '''final ClientProtocolVersion _clientProtocolVersion;
  ClientProtocolVersion get clientProtocolVersion =>
      ClientCapability.useDartStreams && _clientProtocolVersion > ClientProtocolVersion.v1
          ? ClientProtocolVersion.v1 : _clientProtocolVersion;''')
replace('options.dart', 'this.clientProtocolVersion = ClientProtocolVersion.current,',
        'ClientProtocolVersion clientProtocolVersion = ClientProtocolVersion.current,')
replace('options.dart', 'this.dataStream = const DataStreamOptions(),\n  });',
        'this.dataStream = const DataStreamOptions(),\n  }) : _clientProtocolVersion = clientProtocolVersion;')

sdk['rootUri'] = local.resolve().as_uri()
config.write_text(json.dumps(packages, indent=2))
