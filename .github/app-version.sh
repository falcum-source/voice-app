# Sourced by build.yml's Version steps. Sets $base: the version this run builds. Releases count from 1.0.2 (Dec 2026,
# the owner: all platforms on one number; before that 0.1.0 to 0.1.41): the next release is 1.0.(v1.0.* tags + 2).
# With same_version it's the last release's version instead (the newest 1.0.x, or 0.1.41 before the first 1.0.x).
# Test builds say which release they lead up to (1.0.2-test.2200).
tags=$(git ls-remote --tags origin 'refs/tags/v*' | grep -v '\^{}' | sed 's#.*refs/tags/##')
new=$(printf '%s\n' "$tags" | grep -cE '^v1\.0\.[0-9]+$' || true)
old=$(printf '%s\n' "$tags" | grep -cE '^v0\.1\.[0-9]+$' || true)
next="1.0.$((new + 2))"
if [ "$new" -gt 0 ]; then last="1.0.$((new + 1))"; else last="0.1.$((old - 1))"; fi
if [ "${SAME_VERSION:-false}" = true ]; then base="$last"; else base="$next"; fi
