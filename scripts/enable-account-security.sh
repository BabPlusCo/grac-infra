#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# GraspCore prod account security baseline (eu-central-1): CloudTrail, GuardDuty,
# AWS Config (daily) and rules, Security Hub CSPM (FSBP only), and email for
# high-severity GuardDuty findings.
#
# Not OpenTofu. Run once per account and Region; safe to run again.
#
#   export AWS_PROFILE=graspcore-prod
#   ./scripts/enable-account-security.sh --check   # read-only
#   ./scripts/enable-account-security.sh
#
# See docs/SECURITY-POSTURE.md
# ---------------------------------------------------------------------------
set -euo pipefail

ACCOUNT_ID="${ACCOUNT_ID:-520569937554}"
AWS_REGION="${AWS_REGION:-eu-central-1}"
ENV_NAME="${ENV_NAME:-prod}"
TRAIL_NAME="${TRAIL_NAME:-cloudtrail-graspcore-${ENV_NAME}}"
TRAIL_BUCKET="${TRAIL_BUCKET:-s3-cloudtrail-graspcore-${ENV_NAME}-${ACCOUNT_ID}}"
CONFIG_BUCKET="${CONFIG_BUCKET:-s3-config-graspcore-${ENV_NAME}-${ACCOUNT_ID}}"
SNS_TOPIC_ARN="${SNS_TOPIC_ARN:-arn:aws:sns:${AWS_REGION}:${ACCOUNT_ID}:graspcore-${ENV_NAME}-alerts}"
LOG_RETENTION_DAYS="${LOG_RETENTION_DAYS:-365}"
EVENT_RULE="events-guardduty-high-graspcore-${ENV_NAME}"
CONFIG_ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/aws-service-role/config.amazonaws.com/AWSServiceRoleForConfig"
FSBP_ARN="arn:aws:securityhub:${AWS_REGION}::standards/aws-foundational-security-best-practices/v/1.0.0"
export AWS_REGION AWS_PAGER=""

CHECK_ONLY=false
case "${1:-}" in
  "") ;;
  --check) CHECK_ONLY=true ;;
  *) echo "Usage: $0 [--check]" >&2; exit 2 ;;
esac

log() { printf '==> %s\n' "$*"; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

identity="$(aws sts get-caller-identity --query Account --output text 2>/dev/null || true)"
if [[ "$identity" != "$ACCOUNT_ID" ]]; then
  echo "Expected account ${ACCOUNT_ID}; current credentials: ${identity:-none}. Set AWS_PROFILE=graspcore-${ENV_NAME}" >&2
  exit 1
fi

# Private, versioned bucket with TLS required and expiry. The service policy is
# passed in as the statements that come before the TLS deny.
log_bucket() {
  local bucket="$1" statements="$2"

  if ! aws s3api head-bucket --bucket "$bucket" 2>/dev/null; then
    aws s3api create-bucket --bucket "$bucket" \
      --create-bucket-configuration "LocationConstraint=${AWS_REGION}"
  fi
  aws s3api put-public-access-block --bucket "$bucket" \
    --public-access-block-configuration \
    BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
  aws s3api put-bucket-versioning --bucket "$bucket" \
    --versioning-configuration Status=Enabled
  aws s3api put-bucket-lifecycle-configuration --bucket "$bucket" \
    --lifecycle-configuration "{\"Rules\":[{\"ID\":\"expire-logs\",\"Status\":\"Enabled\",\"Filter\":{\"Prefix\":\"\"},\"Expiration\":{\"Days\":${LOG_RETENTION_DAYS}},\"NoncurrentVersionExpiration\":{\"NoncurrentDays\":30}}]}"

  cat >"$tmp/policy.json" <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    ${statements},
    {
      "Sid": "DenyNonTLSRequests",
      "Effect": "Deny",
      "Principal": "*",
      "Action": "s3:*",
      "Resource": ["arn:aws:s3:::${bucket}", "arn:aws:s3:::${bucket}/*"],
      "Condition": {"Bool": {"aws:SecureTransport": "false"}}
    }
  ]
}
EOF
  aws s3api put-bucket-policy --bucket "$bucket" --policy "file://$tmp/policy.json"
}

# ---------------------------------------------------------------------------
# 1. CloudTrail
# ---------------------------------------------------------------------------
log "CloudTrail"
aws cloudtrail describe-trails --include-shadow-trails \
  --query 'trailList[].[Name,IsMultiRegionTrail,IsOrganizationTrail,S3BucketName]' --output table

if aws cloudtrail get-trail --name "$TRAIL_NAME" >/dev/null 2>&1; then
  log "Trail ${TRAIL_NAME} already exists"
elif $CHECK_ONLY; then
  log "[check] would create trail ${TRAIL_NAME} and bucket ${TRAIL_BUCKET}"
else
  log_bucket "$TRAIL_BUCKET" "$(cat <<EOF
{
      "Sid": "AWSCloudTrailAclCheck",
      "Effect": "Allow",
      "Principal": {"Service": "cloudtrail.amazonaws.com"},
      "Action": "s3:GetBucketAcl",
      "Resource": "arn:aws:s3:::${TRAIL_BUCKET}",
      "Condition": {"StringEquals": {"AWS:SourceAccount": "${ACCOUNT_ID}"}}
    },
    {
      "Sid": "AWSCloudTrailWrite",
      "Effect": "Allow",
      "Principal": {"Service": "cloudtrail.amazonaws.com"},
      "Action": "s3:PutObject",
      "Resource": "arn:aws:s3:::${TRAIL_BUCKET}/AWSLogs/${ACCOUNT_ID}/*",
      "Condition": {"StringEquals": {"AWS:SourceAccount": "${ACCOUNT_ID}", "s3:x-amz-acl": "bucket-owner-full-control"}}
    }
EOF
)"
  aws cloudtrail create-trail --name "$TRAIL_NAME" --s3-bucket-name "$TRAIL_BUCKET" \
    --is-multi-region-trail --enable-log-file-validation >/dev/null
fi
if ! $CHECK_ONLY; then
  aws cloudtrail start-logging --name "$TRAIL_NAME"
  aws cloudtrail get-trail-status --name "$TRAIL_NAME" --query '{IsLogging:IsLogging}' --output table
fi

# ---------------------------------------------------------------------------
# 2. GuardDuty: foundational detection + S3 and RDS (Aurora login) protection
# ---------------------------------------------------------------------------
log "GuardDuty"
DETECTOR_ID="$(aws guardduty list-detectors --query 'DetectorIds[0]' --output text)"
if [[ -z "$DETECTOR_ID" || "$DETECTOR_ID" == "None" ]]; then
  if $CHECK_ONLY; then
    log "[check] would create a detector"
    DETECTOR_ID=""
  else
    DETECTOR_ID="$(aws guardduty create-detector --enable \
      --finding-publishing-frequency FIFTEEN_MINUTES --query DetectorId --output text)"
  fi
fi
if [[ -n "$DETECTOR_ID" ]]; then
  if ! $CHECK_ONLY; then
    aws guardduty update-detector --detector-id "$DETECTOR_ID" --features \
      'Name=S3_DATA_EVENTS,Status=ENABLED' \
      'Name=RDS_LOGIN_EVENTS,Status=ENABLED' \
      'Name=EBS_MALWARE_PROTECTION,Status=DISABLED' \
      'Name=EKS_AUDIT_LOGS,Status=DISABLED' \
      'Name=LAMBDA_NETWORK_LOGS,Status=DISABLED'
  fi
  aws guardduty get-detector --detector-id "$DETECTOR_ID" \
    --query 'Features[].[Name,Status]' --output table
fi

# ---------------------------------------------------------------------------
# 3. AWS Config: one recorder per Region. An existing one is left alone.
# ---------------------------------------------------------------------------
log "AWS Config"
EXISTING_RECORDER="$(aws configservice describe-configuration-recorders \
  --query 'ConfigurationRecorders[0].name' --output text)"
if [[ -n "$EXISTING_RECORDER" && "$EXISTING_RECORDER" != "None" && "$EXISTING_RECORDER" != "default" ]]; then
  log "Recorder '${EXISTING_RECORDER}' already exists (set up elsewhere); not changing it"
elif $CHECK_ONLY; then
  log "[check] current recorder: ${EXISTING_RECORDER}; would configure bucket ${CONFIG_BUCKET} and a daily recorder"
else
  aws iam create-service-linked-role --aws-service-name config.amazonaws.com >/dev/null 2>&1 || true

  log_bucket "$CONFIG_BUCKET" "$(cat <<EOF
{
      "Sid": "AWSConfigBucketCheck",
      "Effect": "Allow",
      "Principal": {"Service": "config.amazonaws.com"},
      "Action": ["s3:GetBucketAcl", "s3:ListBucket"],
      "Resource": "arn:aws:s3:::${CONFIG_BUCKET}",
      "Condition": {"StringEquals": {"AWS:SourceAccount": "${ACCOUNT_ID}"}}
    },
    {
      "Sid": "AWSConfigBucketDelivery",
      "Effect": "Allow",
      "Principal": {"Service": "config.amazonaws.com"},
      "Action": "s3:PutObject",
      "Resource": "arn:aws:s3:::${CONFIG_BUCKET}/config/AWSLogs/${ACCOUNT_ID}/Config/*",
      "Condition": {"StringEquals": {"AWS:SourceAccount": "${ACCOUNT_ID}", "s3:x-amz-acl": "bucket-owner-full-control"}}
    }
EOF
)"

  cat >"$tmp/recorder.json" <<EOF
{
  "name": "default",
  "roleARN": "${CONFIG_ROLE_ARN}",
  "recordingGroup": {
    "allSupported": false,
    "includeGlobalResourceTypes": false,
    "resourceTypes": [
      "AWS::ACM::Certificate",
      "AWS::CloudTrail::Trail",
      "AWS::CodeBuild::Project",
      "AWS::EC2::SecurityGroup",
      "AWS::EC2::Subnet",
      "AWS::EC2::VPC",
      "AWS::EC2::Instance",
      "AWS::AutoScaling::AutoScalingGroup",
      "AWS::ECR::Repository",
      "AWS::ECS::Cluster",
      "AWS::ECS::Service",
      "AWS::ECS::TaskDefinition",
      "AWS::ElasticLoadBalancingV2::LoadBalancer",
      "AWS::ElasticLoadBalancingV2::Listener",
      "AWS::ElasticLoadBalancingV2::TargetGroup",
      "AWS::GuardDuty::Detector",
      "AWS::IAM::Role",
      "AWS::IAM::Policy",
      "AWS::IAM::User",
      "AWS::IAM::Group",
      "AWS::KMS::Key",
      "AWS::RDS::DBCluster",
      "AWS::RDS::DBInstance",
      "AWS::RDS::DBSubnetGroup",
      "AWS::S3::Bucket",
      "AWS::SNS::Topic",
      "AWS::SecretsManager::Secret"
    ],
    "recordingStrategy": {"useOnly": "INCLUSION_BY_RESOURCE_TYPES"}
  },
  "recordingMode": {"recordingFrequency": "DAILY"}
}
EOF
  aws configservice put-configuration-recorder --configuration-recorder "file://$tmp/recorder.json"
  aws configservice put-delivery-channel \
    --delivery-channel "name=default,s3BucketName=${CONFIG_BUCKET},s3KeyPrefix=config"
  aws configservice start-configuration-recorder --configuration-recorder-name default
fi
aws configservice describe-configuration-recorder-status \
  --query 'ConfigurationRecordersStatus[].[name,recording,lastStatus]' --output table

# ---------------------------------------------------------------------------
# 4. Config rules
# ---------------------------------------------------------------------------
log "Config rules"
put_rule() {
  local name="graspcore-$1" identifier="$2" parameters="${3:-}"
  local rule="{\"ConfigRuleName\":\"${name}\",\"Source\":{\"Owner\":\"AWS\",\"SourceIdentifier\":\"${identifier}\"}${parameters:+,\"InputParameters\":\"${parameters}\"}}"

  if $CHECK_ONLY; then
    log "[check] would put rule ${name}"
  elif ! aws configservice put-config-rule --config-rule "$rule"; then
    echo "WARN: rule ${name} failed (see above); continuing" >&2
  fi
}

put_rule acm-certificate-expiration ACM_CERTIFICATE_EXPIRATION_CHECK '{\"daysToExpiration\":\"30\"}'
put_rule alb-http-to-https-redirection ALB_HTTP_TO_HTTPS_REDIRECTION_CHECK
put_rule guardduty-rds-protection GUARDDUTY_RDS_PROTECTION_ENABLED
put_rule ecs-containers-nonprivileged ECS_CONTAINERS_NONPRIVILEGED
put_rule ecs-user-for-host-mode ECS_TASK_DEFINITION_USER_FOR_HOST_MODE_CHECK
put_rule ecs-fargate-latest-platform ECS_FARGATE_LATEST_PLATFORM_VERSION
put_rule ecs-container-insights ECS_CONTAINER_INSIGHTS_ENABLED
put_rule ecs-containers-readonly-root ECS_CONTAINERS_READONLY_ACCESS
put_rule ecs-log-configuration ECS_TASK_DEFINITION_LOG_CONFIGURATION
put_rule ecs-network-mode-not-host ECS_TASK_DEFINITION_NETWORK_MODE_NOT_HOST

# ---------------------------------------------------------------------------
# 5. Security Hub CSPM (FSBP only)
# ---------------------------------------------------------------------------
log "Security Hub CSPM (FSBP only)"
if $CHECK_ONLY; then
  log "[check] would enable Security Hub CSPM and subscribe to FSBP"
else
  if ! aws securityhub describe-hub >/dev/null 2>&1; then
    aws securityhub enable-security-hub --no-enable-default-standards
  fi
  aws securityhub batch-enable-standards \
    --standards-subscription-requests "StandardsArn=${FSBP_ARN}" >/dev/null
fi
aws securityhub get-enabled-standards \
  --query 'StandardsSubscriptions[].[StandardsArn,StandardsStatus]' --output table 2>/dev/null \
  || log "Security Hub is not enabled"

# ---------------------------------------------------------------------------
# 6. Email high-severity (7 and above) GuardDuty findings
#    The topic must allow events.amazonaws.com: modules/observability does that,
#    so apply envs/<env> first.
# ---------------------------------------------------------------------------
log "GuardDuty findings to ${SNS_TOPIC_ARN}"
policy="$(aws sns get-topic-attributes --topic-arn "$SNS_TOPIC_ARN" --query 'Attributes.Policy' --output text)"
if ! grep -q 'events.amazonaws.com' <<<"$policy"; then
  echo "WARN: the topic does not allow events.amazonaws.com yet: run tofu apply in envs/${ENV_NAME}, or findings will not arrive" >&2
fi
if $CHECK_ONLY; then
  log "[check] would create EventBridge rule ${EVENT_RULE}"
else
  aws events put-rule --name "$EVENT_RULE" --state ENABLED \
    --description "High-severity GuardDuty findings to the alerts topic" \
    --event-pattern '{"source":["aws.guardduty"],"detail-type":["GuardDuty Finding"],"detail":{"severity":[{"numeric":[">=",7]}]}}' >/dev/null
  aws events put-targets --rule "$EVENT_RULE" \
    --targets "Id=alerts-topic,Arn=${SNS_TOPIC_ARN}" \
    --query 'FailedEntryCount' --output text
fi

log "Done. See docs/SECURITY-POSTURE.md"
