#!/usr/bin/env bash
#
# Rewrites every internal `uniport/workflows/.github/...@main` reference under
# .github/ to `@<ref>`, so a tag pointing at the result loads all nested
# workflows and actions from that same tag instead of from main.
#
# Composite actions cannot reference sibling actions relative to their own
# ref, and `uses:` takes no expressions, so rewriting is the only way to
# make a release self-contained.
#
# Usage: pin-internal-refs.sh <ref> [repo-root]
#   e.g. pin-internal-refs.sh v1.2.0
#        pin-internal-refs.sh pr-91
#
# Fails if any internal @main reference is left afterwards.

set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 ]]; then
  echo "Usage: $0 <ref> [repo-root]" >&2
  exit 2
fi

ref="$1"
root="${2:-.}"

# The ref ends up in YAML and in a perl replacement, so only allow plain tag names.
if [[ ! "$ref" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ || "$ref" == "main" ]]; then
  echo "Error: '$ref' is not a valid ref to pin to" >&2
  exit 2
fi

dir="$root/.github"
if [[ ! -d "$dir" ]]; then
  echo "Error: $dir does not exist" >&2
  exit 2
fi

rewrite='uniport/workflows/\.github/(workflows|actions)/[^@[:space:]]+@main([^A-Za-z0-9._/-]|$)'

mapfile -t files < <(grep -rlE --include="*.yml" --include="*.yaml" "$rewrite" "$dir" || true)
if [[ ${#files[@]} -eq 0 ]]; then
  echo "Error: no internal @main references found under $dir, nothing to pin" >&2
  exit 1
fi

count=$(grep -rhoE --include="*.yml" --include="*.yaml" "$rewrite" "$dir" | wc -l | tr -d ' ')

PIN_REF="$ref" perl -pi -e \
  's{(uniport/workflows/\.github/(?:workflows|actions)/[^@\s]+)\@main(?![A-Za-z0-9._/-])}{$1\@$ENV{PIN_REF}}g' \
  "${files[@]}"

# Deliberately broader than the rewrite pattern: anything that still points this
# repository at main means a consumer of the tag would load code from main.
if leftovers=$(grep -rnE --include="*.yml" --include="*.yaml" 'uniport/workflows/[^[:space:]]*@main([^A-Za-z0-9._/-]|$)' "$dir"); then
  echo "Error: internal references to @main are left after pinning:" >&2
  echo "$leftovers" >&2
  exit 1
fi

echo "Pinned $count internal references in ${#files[@]} files to @$ref"
