"""Apply the trial after apply.py. The Windows checkout can have mixed LF and CRLF."""
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1])
patch = Path(__file__).with_suffix('.patch').read_text(encoding='utf-8')
for line in patch.splitlines():
    if line.startswith('+++ b/src/'):
        path = root / line[len('+++ b/'):]
        path.write_bytes(path.read_bytes().replace(b'\r\n', b'\n'))
subprocess.run(['git', '-c', 'core.autocrlf=false', 'apply', '-'],
               input=patch.encode('utf-8'), cwd=root, check=True)
