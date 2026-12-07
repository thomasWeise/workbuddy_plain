#!/usr/bin/env bash

# Host-side helper for the GitHub Actions post-build verification.
# It runs the real start_session.sh path with named volumes, exports logs,
# and cleans up all temporary Docker resources.
set -o pipefail
set -o nounset
set -o errexit

if [ "$#" -ne 1 ]; then
  echo "usage: $0 IMAGE" >&2
  exit 2
fi

image="$1"
inner="$PWD/resources/verify_plain_inner.sh"
if [ ! -f "$inner" ]; then
  echo "::error::inner verification script not found at $inner" >&2
  exit 1
fi

run_id="${GITHUB_RUN_ID:-$$}"
attempt="${GITHUB_RUN_ATTEMPT:-1}"
container="workbuddy_plain_verify_${run_id}_${attempt}"
configVol="workbuddy_plain_verify_config_${run_id}_${attempt}"
workspaceVol="workbuddy_plain_verify_workspace_${run_id}_${attempt}"
sharedDir="$PWD/.workbuddy_verify_shared"
outdir="$PWD/verification"

mkdir -p "$sharedDir" "$outdir"
chmod 777 "$sharedDir"

docker volume create "$configVol" >/dev/null
docker volume create "$workspaceVol" >/dev/null

cleanup() {
  docker rm -f "$container" >/dev/null 2>&1 || true
  docker volume rm -f "$configVol" "$workspaceVol" >/dev/null 2>&1 || true
  rm -rf "$sharedDir"
}
trap cleanup EXIT

for vol in "$configVol" "$workspaceVol"; do
  docker run --rm --user root --entrypoint chown \
    -v "$vol":/data "$image" user:user /data >/dev/null
done

set +e
docker run --name "$container" \
  -v "$inner:/tmp/verify_plain_inner.src:ro" \
  -v "$configVol:/home/user/.workbuddy" \
  -v "$workspaceVol:/home/user/WorkBuddy" \
  -v "$sharedDir:/home/user/workbuddy-data" \
  "$image" \
  /bin/bash -c 'install -m 0755 /tmp/verify_plain_inner.src /tmp/verify_plain_inner.sh && exec /usr/local/bin/start_session.sh /tmp/verify_plain_inner.sh'
status=$?
set -e

docker cp "$container:/home/user/workbuddy_plain_verification.log" \
  "$outdir/workbuddy_plain_verification.log" >/dev/null 2>&1 || true
docker cp "$container:/tmp/workbuddy_plain_inner_verification.log" \
  "$outdir/workbuddy_plain_inner_verification.log" >/dev/null 2>&1 || true
docker cp "$container:/home/user/workbuddy_plain_versions.md" \
  "$outdir/workbuddy_plain_versions.md" >/dev/null 2>&1 || true

exit "$status"
