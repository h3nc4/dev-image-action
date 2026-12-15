#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Henrique Almeida <me@h3nc4.com>

# Deletes the version of the registry package that push.sh tagged for this run. A refusal is a
# warning, since the package then keeps the tag until it is cleaned by hand.

set -eu

image="${REGISTRY_IMAGE:-}"
if [ -z "${image}" ]; then
  echo "No registry image named, so there is nothing to delete" >&2
  exit 0
fi

api="${GITHUB_API_URL:?GITHUB_API_URL is not set. This runs under GitHub Actions.}"
token="${TOKEN:?TOKEN is not set. The cleanup action passes github.token.}"

warn() {
  echo "::warning::$*, so ${image} stays in the registry until it is deleted by hand"
  exit 0
}

path="${image%:*}"
tag="${image##*:}"
owner="${path#*/}"
owner="${owner%%/*}"
name="${path#*/*/}"
encoded="$(printf '%s' "${name}" | sed 's|/|%2F|g')"

versions() {
  if command -v jq >/dev/null 2>&1; then
    jq -r --arg tag "${tag}" '.[] | select(.metadata.container.tags | index($tag)) | .id'
  elif command -v node >/dev/null 2>&1; then
    TAG="${tag}" node -e '
      let body = "";
      process.stdin.on("data", (chunk) => { body += chunk; });
      process.stdin.on("end", () => {
        for (const v of JSON.parse(body)) {
          if (v.metadata.container.tags.includes(process.env.TAG)) console.log(v.id);
        }
      });'
  else
    return 127
  fi
}

listing="$(mktemp)"
trap 'rm -f "${listing}"' EXIT INT TERM

base=""
for kind in users orgs; do
  status="$(
    curl -sS -G -o "${listing}" -w '%{http_code}' \
      -H "Authorization: token ${token}" -H "Accept: application/vnd.github+json" \
      --data-urlencode "per_page=100" \
      "${api}/${kind}/${owner}/packages/container/${encoded}/versions" || :
  )"
  if [ "${status}" = 200 ]; then
    base="${api}/${kind}/${owner}/packages/container/${encoded}/versions"
    break
  fi
done
if [ -z "${base}" ]; then
  warn "Listing the versions of ${name} answered HTTP ${status:-nothing}"
fi

# shellcheck disable=SC2310 # a missing parser is a warning, never a failure
found="$(versions <"${listing}")" || warn "Reading the version list needs jq or node, and found neither"
if [ -z "${found}" ]; then
  echo "${name} holds no version tagged ${tag}, so there is nothing to delete" >&2
  exit 0
fi

for id in ${found}; do
  status="$(
    curl -sS -o /dev/null -w '%{http_code}' -X DELETE \
      -H "Authorization: token ${token}" "${base}/${id}" || :
  )"
  case "${status}" in
    204) echo "Deleted ${image}, version ${id}" >&2 ;;
    *) warn "Deleting version ${id} answered HTTP ${status:-nothing}" ;;
  esac
done
