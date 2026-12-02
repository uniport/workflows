#!/usr/bin/env bash

# Setup your auth credentials:
# $ export JIRA_BASIC_AUTH_TOKEN=$(echo -n 'YOUR_USERNAME:YOUR_TOKEN' | base64 -w0 -)
# e.g. 'florian.buetler@inventage.com:ATAT...9BCF429'
#
# The JIRA Api is documented here: https://docs.atlassian.com/software/jira/docs/api/REST/9.4.1/#api/2/version-getRemoteVersionLinksByVersionId
set -EeuCo pipefail

declare -r API_URL='https://inventage-all.atlassian.net/rest/api/2'
declare -r PROJECT_KEY=${JIRA_PROJECT_KEY:-'PORTAL'}
declare -r BASIC_AUTH_TOKEN=${JIRA_BASIC_AUTH_TOKEN:-""}

function printUsage {
    cat <<EOF
    Provide the component name, the tag and the full version as arguments

    Usage:
            $0 Portal-Messaging 6.1.0 6.1.0-202305250929-344-6b6afe9

    Only check that the release can be done (credentials, project, versions), change nothing:
            $0 --check Portal-Messaging 6.1.0
EOF
}

function jira() {
    curl --silent --fail-with-body --show-error \
        -H "Authorization: Basic ${BASIC_AUTH_TOKEN}" \
        -H 'Accept: application/json' \
        -H 'Content-Type: application/json' \
        "$@"
}

function getVersions() {
    # Jira Cloud answers 404 (not 401) when the credentials are invalid: the request is treated as
    # anonymous, and anonymous users can't see the project.
    if ! VERSIONS_JSON=$(jira "${API_URL}/project/${PROJECT_KEY}/versions"); then
        echo "Error: Cannot read the versions of Jira project ${PROJECT_KEY}. Has the ATLASSIAN_AUTH_TOKEN expired, or has the account lost access to the project?" >&2
        echo "${VERSIONS_JSON}" >&2
        exit 1
    fi
}

function getVersionField() {
    local versionName=$1
    local field=$2
    jq -r --arg name "${versionName}" --arg field "${field}" \
        '.[] | select(.name == $name) | .[$field] | tostring' <<<"${VERSIONS_JSON}"
}

function renameVersion() {
    local id=$1
    jira -X PUT --url "${API_URL}/version/${id}" \
        --data "$(jq -n --arg name "${RELEASE_NAME}" --arg desc "${NEW_VERSION_DESCRIPTION}" '{name: $name, description: $desc}')"
}

function createVersion() {
    local versionName=$1
    jira -X POST --url "${API_URL}/version" \
        --data "$(jq -n --arg name "${versionName}" --arg project "${PROJECT_KEY}" '{name: $name, project: $project}')"
}

function releaseVersion() {
    local versionId=$1
    local moveUnfixedIssuesTo=$2
    local releaseDate
    releaseDate=$(LC_ALL=en_US.utf8 date +%F)

    jira -X PUT --url "${API_URL}/version/${versionId}" \
        --data "$(jq -n --arg move "${moveUnfixedIssuesTo}" --arg date "${releaseDate}" '{released: true, moveUnfixedIssuesTo: $move, releaseDate: $date}')"
}

CHECK_ONLY=false
if [[ "${1:-}" == "--check" ]]; then
    CHECK_ONLY=true
    shift
fi

if [[ "$#" -lt 2 ]] || { [[ "${CHECK_ONLY}" == false ]] && [[ "$#" -lt 3 ]]; }; then
    printUsage
    exit 1
fi

declare -r COMPONENT="$1"
declare -r NEW_VERSION="$2"
declare -r NEW_VERSION_DESCRIPTION="${3:-}"
declare -r NEXT_NAME="${COMPONENT} NEXT"
declare -r RELEASE_NAME="${COMPONENT} ${NEW_VERSION}"

# The workflow is as follows:
# 1) rename the current "<component> NEXT" version to "<component> <semver>"
# 2) create a new "<component> NEXT" version
# 3) release the renamed version and move its open tickets to the new NEXT version
#
# Each step checks whether it already happened, so a release that failed halfway can be re-run.

getVersions
idRelease=$(getVersionField "${RELEASE_NAME}" id)
idNEXT=$(getVersionField "${NEXT_NAME}" id)

if [[ -n "${idRelease}" ]] && [[ "$(getVersionField "${RELEASE_NAME}" released)" == "true" ]]; then
    echo "--> '${RELEASE_NAME}' is already released, nothing to do"
    exit 0
fi

if [[ -z "${idRelease}" ]] && [[ -z "${idNEXT}" ]]; then
    echo "Error: Neither '${RELEASE_NAME}' nor '${NEXT_NAME}' exists in Jira project ${PROJECT_KEY}" >&2
    exit 1
fi

# An unreleased "<component> <semver>" counts as a re-run only if an earlier run renamed it, which also
# set its description. One created by hand holds none of NEXT's tickets, so releasing it would be wrong.
if [[ -n "${idRelease}" ]] && [[ -n "${NEW_VERSION_DESCRIPTION}" ]] &&
    [[ "$(getVersionField "${RELEASE_NAME}" description)" != "${NEW_VERSION_DESCRIPTION}" ]]; then
    echo "Error: '${RELEASE_NAME}' already exists but wasn't created by a release run (its description isn't '${NEW_VERSION_DESCRIPTION}'). Delete it or merge it into '${NEXT_NAME}' in Jira, then re-run." >&2
    exit 1
fi

if [[ "${CHECK_ONLY}" == true ]]; then
    echo "--> Jira release of '${RELEASE_NAME}' can be done"
    exit 0
fi

if [[ -z "${idRelease}" ]]; then
    echo "--> Renaming '${NEXT_NAME}' (id ${idNEXT}) to '${RELEASE_NAME}'"
    renameVersion "${idNEXT}"
    idRelease="${idNEXT}"
    idNEXT=""
else
    echo "--> '${RELEASE_NAME}' already exists (id ${idRelease}), not renaming"
fi

if [[ -z "${idNEXT}" ]]; then
    echo "--> Creating new '${NEXT_NAME}' version"
    idNEXT=$(createVersion "${NEXT_NAME}" | jq -r '.id')
fi

echo "--> Releasing '${RELEASE_NAME}' (id ${idRelease}), moving open issues to '${NEXT_NAME}' (id ${idNEXT})"
releaseVersion "${idRelease}" "${idNEXT}"
