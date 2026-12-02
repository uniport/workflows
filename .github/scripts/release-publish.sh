#!/usr/bin/env bash
#
# Publishes a release of this repository. Run release-preflight.sh first, in a
# checkout of main with full history, all tags and a push-capable remote.
#
# Usage: release-publish.sh <X.Y.Z>
#
# Steps, each skipped if a previous run already did it:
#   1. Move the [Unreleased] changelog entries to [X.Y.Z] and push that to main.
#   2. On top of that commit, but not on main, pin all internal references to
#      @vX.Y.Z, commit, tag vX.Y.Z and push the tag.
#   3. Point the major tag (v1, v2, ...) at the release commit.
#   4. Create the GitHub release with the changelog section as notes.

set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <X.Y.Z>" >&2
  exit 2
fi

version="$1"
tag="v$version"
major_tag="v${version%%.*}"
remote="${RELEASE_REMOTE:-origin}"
# Copy the scripts: step 2 checks out the changelog commit, which on a re-run
# can be older than the main these scripts (and the preflight) come from.
scripts=$(mktemp -d)
cp "$(dirname "${BASH_SOURCE[0]}")"/*.sh "$scripts/"

# 1. Changelog on main
"$scripts/cut-changelog.sh" "$version"
if ! git diff --quiet -- CHANGELOG.md; then
  git commit -q -m "Release $version" -- CHANGELOG.md
  # Rejected if main moved since the checkout. Nothing has changed yet, so re-run.
  git push "$remote" HEAD:refs/heads/main
  echo "Pushed the changelog for $version to main"
fi
changelog_commit=$(git log -1 --format=%H -S "## [$version] - " HEAD -- CHANGELOG.md)

# 2. Release commit and version tag
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  echo "$tag already exists, not creating it again"
else
  git checkout -q --detach "$changelog_commit"
  "$scripts/pin-internal-refs.sh" "$tag"
  git commit -q -a -m "Pin internal references to $tag"
  git tag -a "$tag" -m "$tag"
  git push "$remote" "refs/tags/$tag"
  echo "Pushed $tag"
fi
tag_commit=$(git rev-parse "$tag^{commit}")

# 3. Major tag
if [[ "$(git rev-parse -q --verify "refs/tags/$major_tag^{commit}" || true)" == "$tag_commit" ]]; then
  echo "$major_tag already points at $tag"
else
  git tag -f "$major_tag" "$tag_commit" >/dev/null
  git push -f "$remote" "refs/tags/$major_tag"
  echo "Moved $major_tag to $tag"
fi

# 4. GitHub release
if gh release view "$tag" >/dev/null 2>&1; then
  echo "The GitHub release for $tag already exists"
else
  notes=$(mktemp)
  git show "$changelog_commit:CHANGELOG.md" | awk -v header="## [$version] - " '
    index($0, header) == 1 { inside = 1; next }
    inside && (/^## / || /^\[[^]]+\]: /) { exit }
    inside { print }
  ' | perl -0pe 's/\A\s+//; s/\s+\z/\n/' >"$notes"
  gh release create "$tag" --verify-tag --title "$tag" --notes-file "$notes"
  echo "Created the GitHub release for $tag"
fi
