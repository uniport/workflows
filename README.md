# Uniport Workflows

A collection of reusable workflows and composite actions to avoid duplicating the content of workflows in GitHub actions.

[![Main build](https://github.com/uniport/workflows/actions/workflows/main.yml/badge.svg)](https://github.com/uniport/workflows/actions/workflows/main.yml)

> [!IMPORTANT]  
> Start with these two articles in the GitHub Actions documentation: [Reusing workflows](https://docs.github.com/en/actions/sharing-automations/reusing-workflows) and [Avoiding duplication](https://docs.github.com/en/actions/sharing-automations/avoiding-duplication)

## Actions

> [!TIP]
> Composite actions available in this repository.

- [Abort if there is uncommitted code](./.github/actions/ensure-no-uncommitted-code)
- [Add Helm repositories](./.github/actions/add-helm-repositories)
- [Disable man-db triggers](./.github/actions/disable-man-db-triggers)
- [Ensures a branch exists and aborts otherwise](./.github/actions/ensure-branch)
- [Parses the package version](./.github/actions/parse-version)
- [Send Rocket.Chat message](./.github/actions/send-rocket-chat-message)
- [Setup Java](./.github/actions/setup-java)
- [Setup Maven Build Variables](./.github/actions/setup-maven-build-variables)
- [Setup Maven Project Version](./.github/actions/set-maven-project-version)
- [Setup Nexus NPM Repository Access](./.github/actions/setup-npm-nexus-access)
- [Setup Node.JS and NPM dependencies](./.github/actions/setup-node-and-dependencies)
- [Validate Version](./.github/actions/validate-version)

## Workflows

> [!TIP]
> Reusable workflows available in this repository.

- [Archetype Update](./.github/workflows/update-archetype.yml)
- [Changelog Update](./.github/workflows/changelog-update.yml)
- [Deploy DEV](./.github/workflows/deploy-dev.yml)
- [Docker Images Move](./.github/workflows/docker-images-move.yml)
- [Git Patch Branch Create](./.github/workflows/git-parch-branch-create.yml)
- [Git Tag Create](./.github/workflows/git-tag.yml)
- [Jira Release](./.github/workflows/jira-release.yml)
- [NPM Lint](./.github/workflows/npm-lint.yml)
- [Nexus Artifacts Move](./.github/workflows/move-nexus-artifacts.yml)
- [Nexus Tag Associate](./.github/workflows/nexus-tag-associate.yml)
- [Nexus Tag Create](./.github/workflows/nexus-tag-create.yml)
- [Nexus Tag Search](./.github/workflows/nexus-tag-search.yml)
- [Setup Maven Build Variables](./.github/workflows/setup-maven-build-variables.yml)
- [Tag Nexus Artifacts](./.github/workflows/nexus-tag-search.yml)
- [Version Bump](./.github/workflows/version-bump.yml)

## SBOM, Attestation & Dependency-Track

The [shared build pipeline](./.github/workflows/shared-build-pipeline.yml) generates a CycloneDX SBOM for every build of the default branch and of `X.Y.x` maintenance branches (configurable via the `sbom_ref_pattern` input, opt out with `generate_sbom: false`):

- **SBOM**: npm frontend sources (production dependencies) plus a syft scan of every Docker image the build pushed, merged into a single `sbom.cyclonedx.json` run artifact. The npm project comes from `sbom_npm_path` (default `frontend/src/main/web`), skipped when that path does not exist. Point it elsewhere for a frontend outside the default path, or set it to an empty string to opt out.
- **Attestation**: the SBOM and a SLSA provenance predicate are attached to each image (by digest) with [cosign](https://github.com/sigstore/cosign), signed with the Uniport key pair. The public key is [cosign.pub](./cosign.pub). Verify with:

  ```sh
  cosign verify-attestation --key cosign.pub --type cyclonedx --insecure-ignore-tlog <image>@<digest>
  cosign verify-attestation --key cosign.pub --type slsaprovenance --insecure-ignore-tlog <image>@<digest>
  ```

- **Dependency-Track**: the SBOM is uploaded to [dtrack.inventage.com](https://dtrack.inventage.com) under the project named after the repository, with the semver prefix of the build version as project version. Each build of a release line replaces the BOM, so the Dependency-Track project always reflects the current release candidate; releases need no additional upload. The upload runs on a self-hosted runner because Dependency-Track is only reachable from the internal network.

These steps live in the standalone reusable workflow [`shared-sbom.yml`](./.github/workflows/shared-sbom.yml). The shared build pipeline calls it automatically. A pipeline that does **not** use the shared build pipeline can reuse the exact same steps by calling `shared-sbom.yml` with the build version once its Docker images are pushed to the staging registry (see `uniport-gateway` for an example):

```yaml
jobs:
  build:
    # ... your build that pushes the Docker images ...
    outputs:
      VERSION: ${{ jobs.build.outputs.VERSION }}
  sbom:
    needs: [build]
    uses: uniport/workflows/.github/workflows/shared-sbom.yml@v1
    with:
      version: ${{ needs.build.outputs.VERSION }}
    secrets:
      NEXUS3_PW: ${{ secrets.NEXUS3_PW }}
      COSIGN_PRIVATE_KEY: ${{ secrets.COSIGN_PRIVATE_KEY }}
      COSIGN_PASSWORD: ${{ secrets.COSIGN_PASSWORD }}
      DEPENDENCY_TRACK_API_KEY: ${{ secrets.DEPENDENCY_TRACK_API_KEY }}
```

### One SBOM per image (opt-in)

By default all images and the npm project end up in one merged SBOM, which is attached to every image and uploaded as one Dependency-Track project. With `per_image_sbom: true` (`sbom_per_image: true` in the shared build pipeline) every image gets its own SBOM instead:

- **SBOM**: the syft scan of the image (without syft's per-file entries), plus the extra sources mapped to that image in `sbom_sources`. `npm_path` / `sbom_npm_path` is ignored in this mode. The SBOMs and a `projects.tsv` (file, image) are stored as the `sbom-per-image` run artifact.
- **Attestation**: each image is attested with its own SBOM only.
- **Dependency-Track**: one project per image, named after the full image name (`<groupId>.<artifactId>`, e.g. `com.inventage.portal.dashboard.dashboard-backend`), under `DEPENDENCY_TRACK_PARENT_UUID`. The repository-named project of the merged mode is no longer updated.

`sbom_sources` maps extra sources to images, one `<image>: <type>:<path>` per line. `<image>` is the full image name or its last segment, `<type>` is currently `npm`. Unknown images, ambiguous names, unsupported types and missing paths fail the build:

```yaml
sbom:
  needs: [build]
  uses: uniport/workflows/.github/workflows/shared-sbom.yml@main
  with:
    version: ${{ needs.build.outputs.VERSION }}
    per_image_sbom: true
    sbom_sources: |
      dashboard-frontend: npm:frontend/src/main/web
```

The Dependency-Track upload needs a self-hosted runner on the internal network; the runner label is configurable via `dtrack_runner` (default: `macduff`). Public repositories point it at a runner group that allows public repositories (e.g. `inventage-ephemeral-linux-amd64`, ideally restricted to this workflow in the runner group settings), or set `upload_to_dependency_track: false` to skip the upload (SBOM generation and attestation still run). The upload job never runs in PR context, so fork code cannot reach the self-hosted runner through this workflow.

Required configuration (attestation and upload are skipped with a notice when the secrets are absent):

| Kind     | Name                           | Purpose                                                   |
| :------- | :----------------------------- | :-------------------------------------------------------- |
| Secret   | `COSIGN_PRIVATE_KEY`           | Signing key for attestations                              |
| Secret   | `COSIGN_PASSWORD`              | Password for the signing key                              |
| Secret   | `DEPENDENCY_TRACK_API_KEY`     | Dependency-Track API key (`BOM_UPLOAD`, project creation) |
| Variable | `DEPENDENCY_TRACK_PARENT_UUID` | Object Identifier of the Uniport parent project           |
| Variable | `DEPENDENCY_TRACK_URL`         | Optional, defaults to `https://dtrack.inventage.com`      |

## Versions

Reference the workflows and actions by the major version tag:

```yaml
uses: uniport/workflows/.github/workflows/release.yml@v1
```

`v1` points at the latest `1.x.y` release. Pin to `@v1.2.3` to stay on one release. A merge to `main` reaches consumers on `@v1` only once it is released, so an urgent fix needs a patch release.

Inside a release, every reference from one workflow or action to another in this repository is pinned to that release's tag. A consumer on `@v1.2.3` therefore also runs the nested workflows and actions from `v1.2.3`. The pinned references live only in the tagged release commit, which sits on top of the changelog commit on `main` but isn't part of `main`. On `main` they stay `@main`.

### Releasing

Run [Release workflows](./.github/workflows/workflows-release.yml) from `main` with the version to release. It must be the next patch, minor or major after the latest release. A new major also needs `confirm_major`, because consumers on the old major tag stop getting updates.

The workflow:

1. checks the version and fails if it is already released,
2. moves the `[Unreleased]` entries in `CHANGELOG.md` to a section for the version and pushes that to `main`,
3. pins all internal references to `@vX.Y.Z` in a commit on top of it, tags it `vX.Y.Z` and pushes the tag,
4. moves the major tag (`v1`) to that commit,
5. creates the GitHub release with the changelog section as notes.

If a run fails, fix the cause and run it again with the same version. It skips the steps that are already done.

### Testing a pull request

For each pull request from a branch in this repository, [Workflows preview](./.github/workflows/workflows-preview.yml) pushes a tag `pr-<number>`. In that tag, all internal references are pinned to `pr-<number>` as well. To test the pull request end to end, point a consumer at the tag:

```yaml
uses: uniport/workflows/.github/workflows/release.yml@pr-91
```

The tag follows every push to the pull request and is deleted when the pull request is closed. Pull requests from forks and from Dependabot get no preview tag.

### Setup

The release and the preview push commits that change workflow files. Only a GitHub App token with the `workflows` permission can push those, so both use the Uniport GitHub App:

- The App is installed on this repository with **Contents** and **Workflows** set to read and write.
- The organization variable `UNIPORT_GITHUB_APP_CLIENT_ID` and the secret `UNIPORT_APP_PRIVATE_KEY` are available to this repository.

Three tag rulesets (Settings → Rules → Rulesets) protect the releases. A bypass applies to a whole ruleset, so creating a release tag and changing one need separate rulesets:

| Ruleset              | Target tags | Rules                                     | Bypass                  |
| :------------------- | :---------- | :---------------------------------------- | :---------------------- |
| Release tag creation | `v*.*.*`    | Restrict creations                        | Uniport GitHub App only |
| Release tags         | `v*.*.*`    | Restrict updates, restrict deletions      | none                    |
| Major version        | `v1`, `v2`  | Restrict creations, updates and deletions | Uniport GitHub App only |

Add a tag to the major version ruleset before releasing the next major.

## Workflows vs. Actions

| Reusable workflows                                                                           | Composite actions                                                                                                            |
| :------------------------------------------------------------------------------------------- | :--------------------------------------------------------------------------------------------------------------------------- |
| A YAML file, very similar to any standard workflow file                                      | An action containing a bundle of workflow steps                                                                              |
| Each reusable workflow is a single file in the `.github/workflows` directory of a repository | Each composite action is a separate repository, or a directory, containing an `action.yml` file and, optionally, other files |
| Called by referencing a specific YAML file                                                   | Called by referencing a repository or directory in which the action is defined                                               |
| Called directly within a job, not from a step                                                | Run as a step within a job                                                                                                   |
| Can contain multiple jobs                                                                    | Does not contain jobs                                                                                                        |
| Each step is logged in real-time                                                             | Logged as one step even if it contains multiple steps                                                                        |
| Can connect a maximum of four levels of workflows                                            | Can be nested to have up to 10 composite actions in one workflow                                                             |
| Can use secrets                                                                              | Cannot use secrets                                                                                                           |

## Development

### Local Testing

Some workflows can be run locally using [act](https://github.com/nektos/act).

Examples:

    act -W '.github/workflows/test-validate-version.yml' --input version=9.5.0-202504281107-91-fc989f5 --container-architecture linux/amd64

    act -j build -W '.github/workflows/test-maven.yml' --secret NEXUS3_PW=test --var NEXUS3_USER=test --container-architecture linux/amd64
