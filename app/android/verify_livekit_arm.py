"""Check the tree-shaken Dart code that actually ships in the APK or Play bundle."""
from pathlib import Path
import sys
from zipfile import ZipFile

package = Path(sys.argv[1])
prefix = 'base/' if package.suffix == '.aab' else ''
with ZipFile(package) as archive:
    for abi in ('armeabi-v7a', 'arm64-v8a'):
        code = archive.read(f'{prefix}lib/{abi}/libapp.so')
        native = abi == 'arm64-v8a'
        for direction in ('outgoing', 'incoming'):
            symbol = f'uniffi_livekit_ffi_fn_func_polled_{direction}_data_stream_manager'
            if (symbol.encode() in code) != native:
                raise SystemExit(f'Unexpected LiveKit {direction} stream binding in {abi}')
        if not native and b'WebDataStreams' not in code:
            raise SystemExit('Missing Dart stream fallback on 32-bit ARM')
        print(f'{abi} LiveKit data streams verified')
