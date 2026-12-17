#!/bin/bash -

# Run the plain WorkBuddy docker container.

# strict error handling
set -o pipefail  # trace ERR through pipes
set -o errtrace  # trace ERR through 'time command' and other functions
set -o nounset   # set -u : exit the script if you try to use an uninitialized variable
set -o errexit   # set -e : exit the script if any statement returns a non-true return value

DEFAULT_SHARED_DIR="/tmp/workbuddy"
DEFAULT_VERSION="latest"
EXEC_MODE_LOCAL="local"

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): We will now run the WorkBuddy docker container."
echo "This script has three optional parameters:"
echo " 1. sharedDir: the path to the directory to be shared with WorkBuddy;"
echo "               defaults to '$DEFAULT_SHARED_DIR', is created if it does not exist."
echo " 2. version  : the version of the image to run, defaults to '$DEFAULT_VERSION'."
echo " 3. execMode : use a local image if equal to '$EXEC_MODE_LOCAL', else uses GHCR image."

sharedDir="${1:-$DEFAULT_SHARED_DIR}"
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Shared directory set to sharedDir='$sharedDir'."
version="${2:-$DEFAULT_VERSION}"
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Using image version='$version'."
execMode="${3:-}"
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Execution mode execMode='$execMode'."


sharedDir="$(realpath "$sharedDir")"
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Fully resolved sharedDir='$sharedDir'."
if [ -d "$sharedDir" ]; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Directory '$sharedDir' exists."
else
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Directory '$sharedDir' does not exist, creating it."
  mkdir -p "$sharedDir"
fi
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): WorkBuddy's filesystem watchdog will set permissions inside the mounted workspace after startup."


echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Enabling the shared screen."
xhost +local:

image="workbuddy_plain"
if [ "$execMode" == "$EXEC_MODE_LOCAL" ]; then
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Using local image since execMode='$execMode'."
else
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Using repository image."
  image="ghcr.io/thomasweise/$image"
fi

image="$image:$version"
echo "$(date +'%0Y-%0m-%0d %0R:%0S'): The WorkBuddy image we will use is '$image'."


# For repository images, make sure the canonical GHCR reference exists locally
# before any docker run can implicitly pull it.
# If GHCR is unreliable, retry via mirrors, tag the result with the canonical
# GHCR reference, and remove every mirror reference again.
# This keeps '$image' usable unchanged by later docker run commands and by
# Dockerfile FROM ghcr.io/... instructions.
if [ "$execMode" != "$EXEC_MODE_LOCAL" ]; then
  mirrors="${WORKBUDDY_GHCR_MIRRORS:-ghcr.chenby.cn}"

  mirror_refs=""
  repo_path=""
  case "$image" in
    ghcr.io/*)
      repo_path="${image#ghcr.io/}"
      repo_path="${repo_path%:*}"
      ;;
  esac
  for mirror in $mirrors; do
    if [ -n "$repo_path" ]; then
      mirror_refs="$mirror_refs $mirror/$repo_path:$version"
    fi
  done

  cleanup_mirror_refs() {
    local ref
    for ref in $mirror_refs; do
      if [ -n "$ref" ] && [ "$ref" != "$image" ]; then
        docker image rm "$ref" >/dev/null 2>&1 || true
      fi
    done
  }
  trap cleanup_mirror_refs EXIT

  pull_image() {
    local ref="$1"
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Pulling image '$ref'."
    docker pull "$ref"
  }

  if docker image inspect "$image" >/dev/null 2>&1; then
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Image '$image' is already present locally."
  else
    if pull_image "$image"; then
      echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Image '$image' pulled from GHCR."
    else
      echo "$(date +'%0Y-%0m-%0d %0R:%0S'): GHCR pull failed; trying configured mirrors." >&2
      if [ -z "$repo_path" ]; then
        echo "$(date +'%0Y-%0m-%0d %0R:%0S'): FAIL: cannot derive mirror path from '$image'." >&2
        exit 1
      fi

      pulled_from_mirror=0
      for mirror in $mirrors; do
        mirror_ref="$mirror/$repo_path:$version"
        echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Trying mirror '$mirror' for '$image'."
        if pull_image "$mirror_ref"; then
          if ! docker tag "$mirror_ref" "$image"; then
            cleanup_mirror_refs
            echo "$(date +'%0Y-%0m-%0d %0R:%0S'): FAIL: could not tag '$mirror_ref' as '$image'." >&2
            exit 1
          fi
          cleanup_mirror_refs
          for ref in $mirror_refs; do
            if [ "$ref" != "$image" ] && docker image inspect "$ref" >/dev/null 2>&1; then
              echo "$(date +'%0Y-%0m-%0d %0R:%0S'): FAIL: mirror reference '$ref' is still present." >&2
              exit 1
            fi
          done
          if ! docker image inspect "$image" >/dev/null 2>&1; then
            echo "$(date +'%0Y-%0m-%0d %0R:%0S'): FAIL: canonical image '$image' is missing after retagging." >&2
            exit 1
          fi
          pulled_from_mirror=1
          echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Pulled via mirror '$mirror' and tagged as '$image'."
          break
        fi
      done

      if [ "$pulled_from_mirror" -ne 1 ]; then
        cleanup_mirror_refs
        echo "$(date +'%0Y-%0m-%0d %0R:%0S'): FAIL: could not pull '$image' from GHCR or mirrors." >&2
        exit 1
      fi
    fi
  fi
  cleanup_mirror_refs
fi


echo "$(date +'%0Y-%0m-%0d %0R:%0S'): We create/enable volumes for persistent storage of WorkBuddy's data."
configVol="workbuddy_plain_config"
workspaceVol="workbuddy_plain_workspace"

for vol in "$configVol" "$workspaceVol"; do
  if ! docker volume inspect "$vol" >/dev/null 2>&1; then
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Volume '$vol' does not yet exist, so we create it."
    docker volume create "$vol"
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): We now set the owner of the volume."
    docker run --rm --user root --entrypoint chown -v "$vol":/data "$image" user:user /data
  fi
done

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): We will now run the WorkBuddy docker image '$image'."

docker run -it --rm \
  --name workbuddy_plain \
  --network host \
  --shm-size=1g \
  -e DISPLAY=$DISPLAY \
  -v /tmp/.X11-unix:/tmp/.X11-unix \
  -v "$sharedDir":/workspace \
  -v "$configVol":/home/user/.workbuddy \
  -v "$workspaceVol":/home/user/WorkBuddy \
  -v /etc/localtime:/etc/localtime:ro \
  -v /etc/timezone:/etc/timezone:ro \
  "$image" \
  "/usr/local/bin/start_session.sh" "/bin/bash"

echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Done."
