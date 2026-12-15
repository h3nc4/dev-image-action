#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Henrique Almeida <me@h3nc4.com>

# Pushes the candidate to the registry under a tag of this run, for the share action, which
# documents every variable read here. A refused login or push is a warning and leaves the
# image to the artifact path.

set -eu

: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is not set. This runs under GitHub Actions.}"
: "${GITHUB_RUN_ID:?GITHUB_RUN_ID is not set. This runs under GitHub Actions.}"

registry="${REGISTRY:-}"
if [ -z "${registry}" ]; then
  exit 0
fi
candidate="${CANDIDATE:?CANDIDATE names the image resolve.sh built.}"
token="${TOKEN:?TOKEN is not set. The share action passes github.token.}"

host="${registry%%/*}"
tag="${registry}:run-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT:-1}"

fallback() {
  echo "::warning::$*, so the image is shared as an artifact instead"
  exit 0
}

printf '%s' "${token}" | docker login "${host}" -u "${GITHUB_ACTOR:-github-actions}" --password-stdin >/dev/null ||
  fallback "Logging in to ${host} failed"
docker tag "${candidate}" "${tag}"
docker push -q "${tag}" >/dev/null || fallback "Pushing ${tag} was refused"

echo "Pushed ${candidate} as ${tag}" >&2
echo "image=${tag}" >>"${GITHUB_OUTPUT}"
