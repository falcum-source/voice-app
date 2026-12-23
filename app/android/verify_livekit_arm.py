"""Check that the APK or Play bundle really comes without LiveKit's native data-stream library (packages/livekit_ffi).

On 32-bit phones that library crashed the app as soon as voice was prepared, and the other phones don't need it either.
"""
from pathlib import Path
import sys
from zipfile import ZipFile

package = Path(sys.argv[1])
prefix = 'base/' if package.suffix == '.aab' else ''
with ZipFile(package) as archive:
    library = [name for name in archive.namelist() if name.endswith('/liblivekit_ffi.so')]
    if library:
        raise SystemExit(f'Unexpected LiveKit library: {", ".join(library)}')
    for abi in ('armeabi-v7a', 'arm64-v8a'):
        # What calls it, in the tree-shaken Dart code that ships.
        if b'uniffi_livekit_ffi' in archive.read(f'{prefix}lib/{abi}/libapp.so'):
            raise SystemExit(f'Unexpected LiveKit stream bindings in {abi}')
        print(f'{abi} has no LiveKit stream library')
