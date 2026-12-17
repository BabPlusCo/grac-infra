# Security posture (GraspCore prod account)

Account-level services in **eu-central-1** for the prod account
`520569937554`. **Not** managed by OpenTofu: enabled by
`scripts/enable-account-security.sh`. Dev is out of
scope unless decided otherwise.

## What is enabled

| Service | Configuration |
|---|---|
| CloudTrail | multi-Region trail `cloudtrail-graspcore-prod`, S3 delivery, log file validation |
| GuardDuty | foundational detection, S3 protection, RDS (Aurora login) protection |
| GuardDuty off | EKS audit logs, EBS malware scan, Lambda network logs |
| AWS Config | one recorder, **daily**, only the listed resource types |
| Config rules | `graspcore-*`: certificate expiry, ALB redirect, GuardDuty RDS protection, ECS hardening |
| Security Hub CSPM | **AWS Foundational Security Best Practices** only |
| Alerts | GuardDuty findings of severity 7 and above, by email through `graspcore-prod-alerts` |

Log buckets `s3-cloudtrail-graspcore-prod-<account>` and
`s3-config-graspcore-prod-<account>`: private, versioned, TLS only. Logs expire
after 365 days (`LOG_RETENTION_DAYS`). Change it if GraspCore or a regulation needs
longer.

Do not enable other standards (CIS, PCI, NIST) unless GraspCore asks.

## Enable it

1. **Allow the alerts.** OpenTofu owns the topic's access policy, so apply first.
   The plan should change only the SNS topic policy.

   ```bash
   cd envs/prod
   tofu plan -out=tfplan
   tofu apply tfplan
   ```

2. **Look before changing anything** (read-only):

   ```bash
   cd ../..
   export AWS_PROFILE=graspcore-prod
   ./scripts/enable-account-security.sh --check
   ```

   Stop if it shows an organization trail or a Config recorder with another
   name: someone manages these centrally, and a second trail costs extra.

3. **Enable:**

   ```bash
   ./scripts/enable-account-security.sh
   ```

   The script can be run again if it stops half way.

## Verify

```bash
export AWS_PROFILE=graspcore-prod AWS_REGION=eu-central-1
aws cloudtrail get-trail-status --name cloudtrail-graspcore-prod --query IsLogging
aws guardduty list-detectors
aws configservice describe-configuration-recorder-status --query 'ConfigurationRecordersStatus[].recording'
aws securityhub get-enabled-standards --query 'StandardsSubscriptions[].StandardsStatus'
aws events list-targets-by-rule --rule events-guardduty-high-graspcore-prod
```

**Test the email.** Create sample findings; those of high severity should arrive
within a few minutes. Archive them afterwards in the GuardDuty console. Tell
whoever receives the alerts first.

```bash
D=$(aws guardduty list-detectors --query 'DetectorIds[0]' --output text)
aws guardduty create-sample-findings --detector-id "$D" \
  --finding-types 'UnauthorizedAccess:IAMUser/InstanceCredentialExfiltration.OutsideAWS'
```

## Day to day

| Signal | Action |
|---|---|
| GuardDuty email (high or critical) | investigate in the GuardDuty console the same day |
| Security Hub **FAILED** control | backlog: fix, suppress with a reason, or accept the risk |
| Config rule **NON_COMPLIANT** | same |

Recording is daily, so findings can lag a day behind a change. Give the first
results 24 hours.

## Expected findings

Likely to show, and already known:

- ECS read-only root filesystem is off (`ecs_readonly_root_filesystem = false`).
- The SES SMTP IAM user has a long-lived access key.
- ECR tags are mutable.

Review each in the console before accepting it.

## Related logs

CloudFront access logs are not part of this baseline. They are enabled in
OpenTofu and go to `s3-cloudfront-logs-graspcore-prod-<account>` (see the root
README, *Operations*). WAF requests have their own log group in us-east-1.

## Not covered

- **us-east-1:** CloudFront and its web ACL live there. GuardDuty, Config and
  Security Hub are enabled in eu-central-1 only. CloudTrail covers all Regions. CloudFront and WAF alarms are separate
  (`modules/observability-edge`, own SNS topic in us-east-1).
- **Account settings** to check by hand: root user MFA and no root access keys,
  S3 Block Public Access for the account, EBS default encryption, IAM password
  policy.
- **Dev account.**

## Cost

Usage-based: GuardDuty by events analysed, Config by items recorded, Security
Hub by checks, CloudTrail by log storage for a first trail. GuardDuty and
Security Hub start with a free trial. Look at Cost Explorer after the first full
month.

## Turning it off

Disable in reverse order in the console. The log buckets are versioned and must
be emptied before they can be deleted.

## Later

Move these into OpenTofu and import the existing resources: one detector,
recorder and hub per account.
