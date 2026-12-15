#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 Henrique Almeida <me@h3nc4.com>

# Runs push.sh and cleanup-registry.sh against stand-ins for docker and curl, which record
# their calls. Needs jq or node.

set -eu

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT INT TERM
mkdir "${work}/bin"
PATH="${work}/bin:${PATH}"
failures=0

check() { # $1=label, $2=expected, $3=file holding the actual value
  actual="$(cat "$3")"
  if [ "$2" = "${actual}" ]; then
    printf '  ok    %s\n' "$1"
  else
    printf '  FAIL  %s\n          expected %s\n          got      %s\n' "$1" "$2" "${actual}"
    failures=$((failures + 1))
  fi
}

cat >"${work}/bin/docker" <<'STUB'
#!/bin/sh
echo "$*" >>"${CALLS}"
case "$1" in
  login) cat >/dev/null; [ -z "${REFUSE_LOGIN:-}" ] ;;
  push) [ -z "${REFUSE_PUSH:-}" ] ;;
esac
STUB
chmod +x "${work}/bin/docker"

push() { # runs push.sh with the environment given as arguments
  : >"${work}/calls"
  : >"${work}/out"
  env CALLS="${work}/calls" GITHUB_OUTPUT="${work}/out" GITHUB_RUN_ID=77 GITHUB_RUN_ATTEMPT=2 \
    GITHUB_ACTOR=bot CANDIDATE=dev:candidate TOKEN=secret "$@" "${root}/push.sh" >"${work}/err" 2>&1
}

echo "push.sh"
push REGISTRY=""
check "no registry does nothing" "" "${work}/calls"

push REGISTRY=ghcr.io/o/img
check "pushes the run tag" "image=ghcr.io/o/img:run-77-2" "${work}/out"
check "logs in, tags and pushes" "login ghcr.io -u bot --password-stdin
tag dev:candidate ghcr.io/o/img:run-77-2
push -q ghcr.io/o/img:run-77-2" "${work}/calls"

push REGISTRY=ghcr.io/o/img REFUSE_LOGIN=1
check "a refused login falls back" "" "${work}/out"
grep -c '^::warning::' "${work}/err" >"${work}/warnings" || :
check "a refused login warns" "1" "${work}/warnings"

push REGISTRY=ghcr.io/o/img REFUSE_PUSH=1
check "a refused push falls back" "" "${work}/out"

cat >"${work}/bin/curl" <<'STUB'
#!/bin/sh
out=""
method=GET
url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out="$2"; shift ;;
    -X) method="$2"; shift ;;
    -w | -H | --data-urlencode) shift ;;
    -*) ;;
    *) url="$1" ;;
  esac
  shift
done
echo "${method} ${url}" >>"${CALLS}"
if [ "${method}" = DELETE ]; then
  printf '%s' "${DELETE_STATUS:-204}"
elif [ -n "${out}" ] && [ "${out}" != /dev/null ]; then
  case "${url}" in
    */users/*) printf '%s' "${LIST_BODY}" >"${out}"; printf '%s' "${LIST_STATUS:-200}" ;;
    *) printf '[]' >"${out}"; printf '404' ;;
  esac
fi
STUB
chmod +x "${work}/bin/curl"

versions='[{"id":11,"metadata":{"container":{"tags":["run-1-1"]}}},{"id":12,"metadata":{"container":{"tags":["run-77-2"]}}}]'
sweep() { # runs cleanup-registry.sh with the environment given as arguments
  : >"${work}/calls"
  env CALLS="${work}/calls" GITHUB_API_URL=https://api.example TOKEN=secret LIST_BODY="${versions}" \
    "$@" "${root}/cleanup-registry.sh" >"${work}/err" 2>&1
}

echo "cleanup-registry.sh"
sweep REGISTRY_IMAGE=""
check "no image does nothing" "" "${work}/calls"

sweep REGISTRY_IMAGE=ghcr.io/o/img:run-77-2
check "deletes only the version of this run" "GET https://api.example/users/o/packages/container/img/versions
DELETE https://api.example/users/o/packages/container/img/versions/12" "${work}/calls"

sweep REGISTRY_IMAGE=ghcr.io/o/img:run-9-9
check "an absent tag deletes nothing" "GET https://api.example/users/o/packages/container/img/versions" "${work}/calls"

sweep REGISTRY_IMAGE=ghcr.io/o/img:run-77-2 DELETE_STATUS=403
grep -c '^::warning::' "${work}/err" >"${work}/warnings" || :
check "a refused delete warns" "1" "${work}/warnings"

sweep REGISTRY_IMAGE=ghcr.io/o/a/b:run-77-2
check "a nested package name is encoded" "GET https://api.example/users/o/packages/container/a%2Fb/versions
DELETE https://api.example/users/o/packages/container/a%2Fb/versions/12" "${work}/calls"

if [ "${failures}" -ne 0 ]; then
  printf '\n%s failed\n' "${failures}"
  exit 1
fi
printf '\nall passed\n'
