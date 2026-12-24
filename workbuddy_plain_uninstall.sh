#!/bin/bash -

# Uninstall the workbuddy_plain container state.
#
# This script is deliberately non-interactive.
# Starting it means deleting all corresponding containers, images, and volumes.
# It removes only resources of this project: it never runs "docker system prune"
# and never deletes unrelated Docker volumes or images.

set -o pipefail
set -o errtrace
set -o nounset
set -o errexit

PROJECT="workbuddy_plain"
IMAGE_LOCAL="workbuddy_plain"
IMAGE_REMOTE="ghcr.io/thomasweise/workbuddy_plain"
CONTAINERS=("workbuddy_plain" "workbuddy")
VOLUMES=("workbuddy_plain_config" "workbuddy_plain_workspace")
MAX_TRIES="${MAX_TRIES:-3}"
failures=0

log() {
  echo "$(date +'%0Y-%0m-%0d %0R:%0S'): $*"
}

announce_plan() {
  log "WARNING: This script is non-interactive."
  log "It will permanently delete the containers, images, and volumes of '$PROJECT'."
  log "Volumes to delete: ${VOLUMES[*]}"
  log "Containers to delete: ${CONTAINERS[*]}"
  log "Images to delete: all tags of '$IMAGE_LOCAL' and '$IMAGE_REMOTE'."
  log "This script does not delete unrelated Docker volumes or images."
}

container_exists() {
  docker container inspect "$1" >/dev/null 2>&1
}

volume_exists() {
  docker volume inspect "$1" >/dev/null 2>&1
}

image_exists() {
  docker image inspect "$1" >/dev/null 2>&1
}

list_project_images() {
  docker image ls --format '{{.Repository}}:{{.Tag}}' 2>/dev/null \
    | grep -E "^(${IMAGE_LOCAL}|${IMAGE_REMOTE}):" \
    || true
}

container_belongs_to_project() {
  local name="$1"
  local image=""
  image="$(docker container inspect --format '{{.Config.Image}}' "$name" 2>/dev/null || true)"
  case "$image" in
    *"$IMAGE_LOCAL"*|*"$IMAGE_REMOTE"*) return 0 ;;
    *) return 1 ;;
  esac
}

remove_users_of_volume() {
  local volume="$1"
  local ids=""
  ids="$(docker ps -a --filter "volume=$volume" --format '{{.ID}}' 2>/dev/null || true)"
  if [ -z "$ids" ]; then
    log "No containers found that use volume '$volume'."
    return 0
  fi
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    log "Removing container '$id' because it uses volume '$volume'."
    docker container rm -f "$id" >/dev/null 2>&1 || true
  done <<< "$ids"
}

try_remove_container() {
  local name="$1"
  local attempt=""
  for ((attempt = 1; attempt <= MAX_TRIES; attempt++)); do
    if ! container_exists "$name"; then
      log "Container '$name' no longer exists."
      return 0
    fi
    log "Stopping container '$name' (attempt $attempt of $MAX_TRIES)."
    docker container stop "$name" >/dev/null 2>&1 || true
    log "Removing container '$name' (attempt $attempt of $MAX_TRIES)."
    docker container rm -f "$name" >/dev/null 2>&1 || true
    if ! container_exists "$name"; then
      log "Container '$name' has been removed."
      return 0
    fi
    log "WARNING: Container '$name' still exists after attempt $attempt."
  done
  log "ERROR: Could not remove container '$name'."
  return 1
}

try_remove_volume() {
  local name="$1"
  local attempt=""
  for ((attempt = 1; attempt <= MAX_TRIES; attempt++)); do
    if ! volume_exists "$name"; then
      log "Volume '$name' no longer exists."
      return 0
    fi
    remove_users_of_volume "$name"
    log "Removing volume '$name' (attempt $attempt of $MAX_TRIES)."
    docker volume rm -f "$name" >/dev/null 2>&1 || true
    if ! volume_exists "$name"; then
      log "Volume '$name' has been removed."
      return 0
    fi
    log "WARNING: Volume '$name' still exists after attempt $attempt."
  done
  log "ERROR: Could not remove volume '$name'."
  return 1
}

try_remove_image() {
  local name="$1"
  local attempt=""
  for ((attempt = 1; attempt <= MAX_TRIES; attempt++)); do
    if ! image_exists "$name"; then
      log "Image '$name' no longer exists."
      return 0
    fi
    log "Removing image '$name' (attempt $attempt of $MAX_TRIES)."
    docker image rm -f "$name" >/dev/null 2>&1 || true
    if ! image_exists "$name"; then
      log "Image '$name' has been removed."
      return 0
    fi
    log "WARNING: Image '$name' still exists after attempt $attempt."
  done
  log "ERROR: Could not remove image '$name'."
  return 1
}

log "Welcome to the '$PROJECT' uninstallation script."
if ! command -v docker >/dev/null 2>&1; then
  log "ERROR: The 'docker' command is not available."
  exit 1
fi
announce_plan

log "Showing state before deletion."
docker volume ls || true
for name in "${VOLUMES[@]}"; do
  log "Containers using volume '$name':"
  docker ps -a --filter "volume=$name" --format '{{.ID}} {{.Names}} {{.Image}} {{.Status}}' || true
done

for name in "${CONTAINERS[@]}"; do
  if [ "$name" = "workbuddy" ] && container_exists "$name" && ! container_belongs_to_project "$name"; then
    log "Skipping container 'workbuddy': its image does not belong to '$PROJECT'."
    continue
  fi
  if ! try_remove_container "$name"; then
    failures=$((failures + 1))
  fi
done

for name in "${VOLUMES[@]}"; do
  if ! try_remove_volume "$name"; then
    failures=$((failures + 1))
  fi
done

log "Removing all project image tags."
while IFS= read -r name; do
  [ -n "$name" ] || continue
  if ! try_remove_image "$name"; then
    failures=$((failures + 1))
  fi
done < <(list_project_images)

log "Final verification."
for name in "${CONTAINERS[@]}"; do
  if container_exists "$name"; then
    log "ERROR: Container '$name' still exists."
  else
    log "OK: Container '$name' is gone."
  fi
done
for name in "${VOLUMES[@]}"; do
  if volume_exists "$name"; then
    log "ERROR: Volume '$name' still exists."
  else
    log "OK: Volume '$name' is gone."
  fi
done
log "Checking for remaining project image tags."
remaining="$(list_project_images)"
if [ -n "$remaining" ]; then
  log "ERROR: Some project images still exist: $remaining"
else
  log "OK: No project image tags remain."
fi

if [ "$failures" -gt 0 ]; then
  log "Finished with $failures failure(s). Please inspect the output above."
  exit 1
fi
log "Done. '$PROJECT' containers and volumes have been removed."
