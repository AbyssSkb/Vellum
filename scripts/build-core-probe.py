"""Link an @testable probe against SwiftPM's actual debug build of VellumCore."""

import argparse
import hashlib
import json
from pathlib import Path
import platform
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('root', type=Path)
parser.add_argument('driver', type=Path)
parser.add_argument('executable', type=Path)
parser.add_argument('--scratch-path', type=Path)
parser.add_argument('--manifest', action='append', type=Path)
args = parser.parse_args()

root = args.root.resolve()
build = ['swift', 'build', '--package-path', root, '--build-system', 'native', '--configuration', 'debug']
if args.scratch_path:
    build.extend(['--scratch-path', args.scratch_path])
subprocess.run([*build, '--target', 'VellumCore'], check=True)
binary = Path(subprocess.check_output([*build, '--show-bin-path'], text=True).strip())
mapping = json.loads((binary / 'VellumCore.build/output-file-map.json').read_text())
objects = sorted(entry['object'] for entry in mapping.values() if 'object' in entry)
if not objects:
    raise SystemExit('VellumCore object map is empty')
subprocess.run([
    'xcrun', 'swiftc', '-parse-as-library', '-swift-version', '6', '-g',
    '-target', platform.machine() + '-apple-macos15.0',
    '-I', binary / 'Modules', args.driver, *objects, '-o', args.executable,
], check=True)

if args.manifest:
    manifest = []
    for source in sorted(mapping):
        if source:
            path = Path(source).resolve()
            manifest.append({'path': str(path.relative_to(root)), 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()})
    data = json.dumps(manifest, indent=2)
    for path in args.manifest:
        path.write_text(data)
