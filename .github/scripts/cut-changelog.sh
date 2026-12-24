#!/usr/bin/env bash
#
# Turns the entries under `## [Unreleased]` in CHANGELOG.md into a
# `## [X.Y.Z] - <date>` section, leaves an empty [Unreleased] section above it
# and updates the compare links at the bottom.
#
# Usage: cut-changelog.sh <X.Y.Z> [date] [changelog-file]
#
# Does nothing if the version already has a section, so a re-run of a failed
# release doesn't add a second one. Fails if [Unreleased] has no entries.

set -euo pipefail

if [[ $# -lt 1 || $# -gt 3 ]]; then
  echo "Usage: $0 <X.Y.Z> [date] [changelog-file]" >&2
  exit 2
fi

version="$1"
date="${2:-$(date -u +%Y-%m-%d)}"
file="${3:-CHANGELOG.md}"

if [[ ! "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "Error: '$version' is not a version of the form X.Y.Z" >&2
  exit 2
fi

if grep -qF "## [$version]" "$file"; then
  echo "$file already has a section for $version, not changing it"
  exit 0
fi

if ! grep -qE '^## \[Unreleased\][[:space:]]*$' "$file"; then
  echo "Error: $file has no '## [Unreleased]' section" >&2
  exit 1
fi

# Any non-blank line between [Unreleased] and the next section counts as an entry.
entries=$(awk '
  /^## \[Unreleased\]/ { inside = 1; next }
  inside && (/^## / || /^\[[^]]+\]: /) { exit }
  inside && NF { n++ }
  END { print n + 0 }
' "$file")
if [[ "$entries" -eq 0 ]]; then
  echo "Error: [Unreleased] in $file is empty, nothing to release" >&2
  exit 1
fi

link_pattern='^\[[Uu]nreleased\]: https://github\.com/[^ ]+/compare/[^ ]+\.\.\.main[[:space:]]*$'
if ! grep -qE "$link_pattern" "$file"; then
  echo "Error: $file has no '[unreleased]: .../compare/<from>...main' link" >&2
  exit 1
fi

VERSION="$version" DATE="$date" perl -0pi -e '
  s{^## \[Unreleased\][ \t]*\n}{## [Unreleased]\n\n## [$ENV{VERSION}] - $ENV{DATE}\n}m
    or die "could not add the version section\n";
  s{^\[[Uu]nreleased\]: (https://github\.com/\S+/compare/)(\S+)\.\.\.main[ \t]*$}{[unreleased]: $1v$ENV{VERSION}...main\n[$ENV{VERSION}]: $1$2...v$ENV{VERSION}}m
    or die "could not update the compare links\n";
' "$file"

echo "Moved the [Unreleased] entries in $file to [$version] - $date"
