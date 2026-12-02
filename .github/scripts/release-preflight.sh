#!/usr/bin/env bash
#
# Checks a requested release version before the release workflow changes
# anything. Run it in a checkout of main with full history and all tags.
#
# Usage: release-preflight.sh <X.Y.Z> <confirm-major: true|false>
#
# Fails when the version
#   - is not X.Y.Z,
#   - is not higher than the latest other release tag,
#   - is not the next patch, minor or major after it,
#   - starts a new major (or a first release other than 1.x) without
#     confirm-major=true,
#   - is already released (tag, GitHub release and major tag all in place),
#   - has a tag that isn't exactly its changelog commit on main with the
#     internal references pinned.
# A release that stopped halfway passes, and the workflow resumes it.

set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <X.Y.Z> <confirm-major: true|false>" >&2
  exit 2
fi

version="$1"
confirm_major="$2"

fail() {
  echo "::error::$*" >&2
  exit 1
}

semver='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
[[ "$version" =~ $semver ]] || fail "'$version' is not a version of the form X.Y.Z"
major="${BASH_REMATCH[1]}"

tag="v$version"
major_tag="v$major"

latest=$(git tag -l 'v*.*.*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | grep -vxF "$tag" | sort -V | tail -n 1 || true)

if [[ -n "$latest" ]]; then
  IFS=. read -r l_major l_minor l_patch <<<"${latest#v}"
  highest=$(printf '%s\n%s\n' "$latest" "$tag" | sort -V | tail -n 1)
  if [[ "$highest" != "$tag" ]]; then
    fail "$tag is not higher than the latest release $latest"
  fi
  next_patch="$l_major.$l_minor.$((l_patch + 1))"
  next_minor="$l_major.$((l_minor + 1)).0"
  next_major="$((l_major + 1)).0.0"
  case "$version" in
    "$next_patch" | "$next_minor") ;;
    "$next_major")
      if [[ "$confirm_major" != "true" ]]; then
        fail "$tag starts a new major version. Consumers on @v$l_major stop getting updates. Re-run with confirm_major to go ahead"
      fi
      ;;
    *) fail "$tag does not follow $latest. Use $next_patch, $next_minor or $next_major" ;;
  esac
else
  if [[ "$major" != "1" && "$confirm_major" != "true" ]]; then
    fail "There are no releases yet and $tag would start at major $major, not 1. Re-run with confirm_major to go ahead"
  fi
  echo "No earlier release tags, $tag will be the first release"
fi

# The commit on main that added this version's changelog section, if any.
changelog_commit=$(git log -1 --format=%H -S "## [$version] - " HEAD -- CHANGELOG.md)

if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  [[ -n "$changelog_commit" ]] || fail "$tag exists, but main has no changelog section for $version"
  tag_commit=$(git rev-parse "$tag^{commit}")
  tag_parent=$(git rev-parse "$tag_commit^")
  if [[ "$tag_parent" != "$changelog_commit" ]]; then
    fail "$tag points at $tag_commit, which is not the release commit on top of the changelog commit $changelog_commit"
  fi
  # The parent alone proves nothing: anyone who can create tags could put any
  # content on top of the changelog commit. Pin it again and compare the trees.
  worktree=$(mktemp -d)
  git worktree add -q --detach "$worktree" "$changelog_commit"
  "$(dirname "${BASH_SOURCE[0]}")/pin-internal-refs.sh" "$tag" "$worktree" >/dev/null
  expected_tree=$(git -C "$worktree" add -A && git -C "$worktree" write-tree)
  git worktree remove --force "$worktree"
  if [[ "$(git rev-parse "$tag^{tree}")" != "$expected_tree" ]]; then
    fail "$tag does not contain the changelog commit $changelog_commit with references pinned to $tag. Do not release it"
  fi
  major_commit=$(git rev-parse -q --verify "refs/tags/$major_tag^{commit}" || true)
  if [[ "$major_commit" == "$tag_commit" ]] && gh release view "$tag" >/dev/null 2>&1; then
    fail "$tag is already released"
  fi
  echo "$tag exists, resuming the release from there"
elif [[ -n "$changelog_commit" ]]; then
  echo "The changelog already has $version (commit $changelog_commit), resuming the release from there"
else
  echo "Releasing $tag"
fi
