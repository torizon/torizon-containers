#!/bin/sh

RELEASE_ALIASES=$(sed -n 's/^[[:space:]]*alias:[[:space:]]*//p' ci-scripts/container-versions/*.yml |
  tr -d "\"'[]" |
  sed 's/[[:space:]]*,[[:space:]]*/,/g; s/^[[:space:]]*//; s/[[:space:]]*$//' |
  sort -u)

if [ -z "$RELEASE_ALIASES" ]; then
  echo "No alias found in ci-scripts/container-versions/*.yml" >&2
  exit 1
fi

if [ "$(printf '%s\n' "$RELEASE_ALIASES" | wc -l)" -ne 1 ]; then
  echo "Aliases disagree across ci-scripts/container-versions/*.yml:" >&2
  printf '%s\n' "$RELEASE_ALIASES" >&2
  exit 1
fi

# alias is a list, e.g. [wrynose, forky-wrynose]; the first entry is
# the canonical one used for the staging/rc image tag.
RELEASE_TAG=$(printf '%s\n' "$RELEASE_ALIASES" | cut -d',' -f1)

# Hotfix branches (hotfix/<release tag>) get their own rc tag so main's is left alone
IS_HOTFIX_BRANCH="false"
RC_TAG="${RELEASE_TAG}-rc"
case "${CI_COMMIT_BRANCH:-}" in
  hotfix/*)
    IS_HOTFIX_BRANCH="true"
    RC_TAG="${RELEASE_TAG}-hotfix-rc"
    ;;
esac

IS_RELEASE_BRANCH="false"

if [ "${CI_COMMIT_REF_PROTECTED:-}" = "true" ] && [ -n "${CI_COMMIT_BRANCH:-}" ] &&
  [ "${CI_PIPELINE_SOURCE:-}" != "merge_request_event" ] &&
  [ "${MAKE_RC_RELEASE:-false}" = "true" ]; then
  IS_RELEASE_BRANCH="true"
fi

export RELEASE_TAG
export IS_RELEASE_BRANCH
export IS_HOTFIX_BRANCH
export RC_TAG
