#!/usr/bin/env bash
# Reads stdin JSON: family, container_name, fallback_image, region, profile (optional).
# Emits {"image": "..."} — latest ACTIVE revision's image, or fallback when
# the family does not exist yet (greenfield apply).
set -euo pipefail

query="$(cat)"
family="$(echo "$query" | jq -r '.family')"
container="$(echo "$query" | jq -r '.container_name')"
fallback="$(echo "$query" | jq -r '.fallback_image')"
region="$(echo "$query" | jq -r '.region')"
profile="$(echo "$query" | jq -r '.profile // empty')"

export AWS_DEFAULT_REGION="$region"
if [ -n "$profile" ] && [ "$profile" != "null" ]; then
  export AWS_PROFILE="$profile"
fi

aws_args=()
if [ -n "$profile" ] && [ "$profile" != "null" ]; then
  aws_args=(--profile "$profile")
fi

emit_fallback() {
  jq -n --arg image "$fallback" '{image: $image}'
}

list_json="$(
  aws "${aws_args[@]}" ecs list-task-definitions \
    --family-prefix "$family" \
    --status ACTIVE \
    --sort DESC \
    --max-items 1 \
    --output json 2>/dev/null || echo '{}'
)"
arn="$(echo "$list_json" | jq -r '.taskDefinitionArns[0] // empty')"

if [ -z "$arn" ] || [ "$arn" = "None" ]; then
  emit_fallback
  exit 0
fi

fetch_defs() {
  local task_def_ref="$1"
  aws "${aws_args[@]}" ecs describe-task-definition \
    --task-definition "$task_def_ref" \
    --query 'taskDefinition.containerDefinitions' \
    --output json 2>/dev/null
}

defs="$(fetch_defs "$arn")"
if [ -z "$defs" ]; then
  defs="$(fetch_defs "$family")"
fi

if [ -z "$defs" ]; then
  emit_fallback
  exit 0
fi

image="$(echo "$defs" | jq -r --arg c "$container" '.[] | select(.name == $c) | .image' | head -n1)"

if [ -z "$image" ] || [ "$image" = "null" ]; then
  image="$fallback"
fi

jq -n --arg image "$image" '{image: $image}'
