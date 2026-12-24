# Changelog

All notable changes to this project will be documented in this file. The changes should be categorized under one of
these sections: `Added`, `Changed`, `Deprecated`, `Removed`, `Fixed` or `Security`.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `shared-sbom.yml` / `shared-build-pipeline.yml`: opt-in per-image SBOMs (`per_image_sbom` / `sbom_per_image`, default off). Every image gets its own SBOM (syft image scan without per-file entries, plus the npm project mapped to it in `sbom_sources`), is attested with that SBOM only, and is uploaded as its own Dependency-Track project named after the full image name. The merged mode stays the default and is unchanged. New inputs `per-image` / `sources` in `generate-sbom` and `manifest` in `upload-sbom-dependency-track`
- Added workflows and actions for running the release pipeline with github actions ([PORTAL-1673](https://inventage-all.atlassian.net/browse/PORTAL-1673))
- Added `shared-dependabot-automerge.yml`: approves and rebase-merges Dependabot PRs after the calling repository's build passed, based on a per-group merge policy (`merge_policy` input; majors, test dependencies and ungrouped/internal dependencies always stay human-reviewed). Merges as the Uniport GitHub App so the regular pipelines on the default branch still trigger; any human commit on a Dependabot branch disarms auto-merge ([GH-51](https://github.com/uniport/workflows/pull/51))
- `shared-build-pipeline.yml` now generates a CycloneDX SBOM (npm frontend sources + syft scan of every pushed Docker image), attests SBOM and SLSA provenance to each image via cosign (key-based, public key published as `cosign.pub`), and uploads the SBOM to Dependency-Track. Runs on the default branch and `X.Y.x` maintenance branches (`sbom_ref_pattern` input, opt out via `generate_sbom: false`); attestation and upload are skipped with a notice when the new optional secrets (`COSIGN_PRIVATE_KEY`, `COSIGN_PASSWORD`, `DEPENDENCY_TRACK_API_KEY`) are absent. New base actions: `nexus-list-docker-images`, `generate-sbom`, `upload-sbom-dependency-track` (see the README section "SBOM, Attestation & Dependency-Track")
- Added `dependabot-pr.yml`: validates Dependabot PRs before merge, since the main workflow skips `dependabot/**` branches. Runs read-only and secret-free: classifies the update via `dependabot/fetch-metadata`, runs `actionlint`, fails when a PR adds an external action not pinned to a commit SHA, and runs the Prettier tooling check for npm updates. Also pins the remaining third-party actions to commit SHAs and adds `.github/actionlint.yaml` declaring the self-hosted `macduff` label ([GH-57](https://github.com/uniport/workflows/pull/57))
- Extracted the SBOM generation, attestation and Dependency-Track upload from `shared-build-pipeline.yml` into a standalone reusable workflow `shared-sbom.yml`. The shared build pipeline now calls it (no behaviour change); pipelines that do not use the shared build pipeline (e.g. `uniport-gateway`) can reuse the exact same supply-chain steps by calling `shared-sbom.yml` with the build version. The Dependency-Track upload can be disabled with `upload_to_dependency_track: false` for repositories that cannot use a self-hosted internal-network runner (e.g. public repositories); SBOM generation and attestation still run
- `shared-sbom.yml` accepts a `dtrack_runner` input (default: `macduff`) selecting the self-hosted runner label for the Dependency-Track upload job, so public repositories (e.g. `uniport-gateway`) can run the upload on a runner group that allows public repositories (e.g. `inventage-ephemeral-linux-amd64`) instead of skipping it. The upload job never runs in PR context (branch gate), so fork code cannot reach the self-hosted runner through this workflow
- `shared-build-pipeline.yml` and `shared-maven-build.yml` accept a `multi_arch_build` input (default `true`), so a build that only verifies a change can produce single-platform images instead of spending several minutes publishing an `amd64`/`arm64` manifest that nothing deploys

### Changed

- `generate-sbom` now scans the built Docker images with syft concurrently (4 at a time) instead of sequentially. The scans are network-bound at roughly 30 seconds per image, so on multi-image builds this cuts several minutes off the SBOM job, which sits on the critical path of the shared pipeline (measured on `notification` with 12 images: scan block down from ~6 minutes). Per-scan output is written to log files and emitted as collapsible log groups, and a failing scan still fails the step and names the affected image
- The npm part of the SBOM is now generated whenever `sbom_npm_path` (default `frontend/src/main/web`) exists, and skipped with a notice when it does not. `conversation`, `dashboard` and `notification` gain their npm dependency tree in the SBOM; repositories without an npm project need no configuration. Set `sbom_npm_path: ''` to opt out
- Grouped this repository's own Dependabot updates (one PR per ecosystem instead of one per action reference) and added a 30 day cooldown, since every repository consumes these workflows at `@main` and anything merged here is live fleet-wide immediately. The Dependabot PR checks are now gated on the `dependabot/**` branch rather than the actor, so a human commit pushed onto a Dependabot branch no longer skips actionlint, the SHA-pin check and prettier; the npm check decides from the diff whether npm manifests changed. Auto-merge is deliberately not enabled here ([GH-73](https://github.com/uniport/workflows/pull/73))

### Fixed

- `nexus-tag-associate.yml`, `nexus-artifacts-move.yml` and `nexus-tag-search.yml` sent unencoded quotes in the query string, which Nexus rejects with 400 since 2026-12-24. This broke the docker, helm and npm tagging of builds calling `tag-nexus-artifacts.yml` or `nexus-tag.yml`. The parameters are now URL-encoded, and associate and search print the response body on errors
- `copy-docker-images` failed with `not found` when pulling skopeo: Quay rebuilt `quay.io/skopeo/stable:v1.22.2` on 2026-09-18 and deleted the manifest the action was pinned to. The pin now points at the current digest. This broke the GHCR mirror of `uniport-gateway` releases
- The shared release workflow can be re-run after a failed release. Before, a re-run failed on every step the first run had already done (git tag, Nexus move, version bump, archetype registration), and the changelog step added a second section for the same version. The Jira release, git tag, changelog, version bump and Nexus move now skip work that is already done. A new `preflight` job checks the existing tag and Jira access before anything irreversible runs; `jiraRelease.sh` explains a Jira 404 as a likely expired `ATLASSIAN_AUTH_TOKEN` and takes the project from the new `project_key` input (default `PORTAL`). The release announcement now runs when no job failed, so repositories without a Jira prefix or archetype component no longer lose it to a skipped job ([GH-91](https://github.com/uniport/workflows/pull/91))
- `shared-maven-build.yml` runs `mvn install` instead of `mvn deploy` on `dependabot/*` branches. Dependabot PR builds published an RC to Nexus staging in every repository using the shared build pipeline, although the callers are meant to build without publishing ([GH-85](https://github.com/uniport/workflows/issues/85)). All other branches keep running `mvn deploy`

### Security

- Pinned the container images run by composite actions by digest, since their tags are mutable and both actions run with registry credentials: `quay.io/skopeo/stable:v1.22.2` in `copy-docker-images` and `peschee/zx:2.0.0` in `release-docker-images`
- `generate-sbom` now verifies the sha256 checksum of the downloaded `cyclonedx-cli` binary before executing it

### Fixed

- `shared-maven-build.yml` and `main-maven-build.yml` now export `HELM_REGISTRY_CONFIG` from the Maven step with `$HOME` expanded. As an `env:` value the tilde reached helm unexpanded, so OCI chart credentials came from the macOS keychain instead of the entries `docker/login-action` writes
- `shared-maven-build.yml` now touches Avro schemas before the build, so `avro-maven-plugin` always regenerates and the clean-workspace check catches drift in committed generated sources every run instead of only on a freshly cloned workspace
- `release-docker-images` now also copies cosign attestation and signature tags (`sha256-<digest>.att`/`.sig`) when promoting Docker images from staging to release, so released images stay verifiable after staging cleanup; image copies now run sequentially and properly fail the job on errors
- `copy-docker-images` now also copies the cosign attestation and signature tags (`sha256-<digest>.att`/`.sig`) alongside the image, so images mirrored to another registry (e.g. the public GitHub Container Registry) stay verifiable with `cosign verify-attestation`
- `shared-maven-build.yml` now checks out the PR head under `pull_request_target` so Dependabot PR builds verify the proposed changes instead of the base branch
- `publish-spotbugs-report` and `publish-checkstyle-report` now publish the report before failing on violations, and no longer add a confusing secondary failure when the analysis cannot run because an earlier build step failed (e.g. unresolvable dependencies) ([GH-50](https://github.com/uniport/workflows/pull/50))
- Dependabot now also checks the actions pinned in our composite actions under `.github/actions/`, which `directory: '/'` never covered ([dependabot-core#6345](https://github.com/dependabot/dependabot-core/issues/6345))

[unreleased]: https://github.com/uniport/workflows/compare/73134d30c856eaabc9c891492f265b896517382c...main
