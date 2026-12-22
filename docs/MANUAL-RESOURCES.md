# Resources outside this code (prod account 520569937554, dev account 214041897411)

An apply neither creates nor removes these. Rebuilding an account means creating them again.

## State backend

| Resource | Prod | Dev |
|---|---|---|
| S3 bucket | `s3-tfstate-graspcore-prod-520569937554` | `s3-tfstate-graspcore-dev-214041897411` |
| DynamoDB lock table | `dynamodb-lock-graspcore-prod` | `dynamodb-lock-graspcore-dev` |

## Certificates (ACM, DNS validated)

| Domain | Region | Used by |
|---|---|---|
| `graspcore.com`, `www.graspcore.com` | eu-central-1 | ALB (prod) |
| `media.graspcore.com`, `video.graspcore.com` | us-east-1 | media CloudFront (prod). `video` is on the certificate only: no distribution or DNS record yet |
| `vpn.graspcore.com` | eu-central-1 | Client VPN (prod) |
| `dev.graspcore.com` | eu-central-1 | ALB (dev) |
| `media.dev.graspcore.com` (+ `video.dev`) | us-east-1 | media CloudFront (dev) |
| `vpn-dev.graspcore.com` | eu-central-1 | Client VPN (dev) |

**Keep the validation CNAME records in DNS**, or the certificates will not renew.

## Client VPN (eu-central-1)

| Item | Prod | Dev |
|---|---|---|
| Endpoint | `cvpn-endpoint-0b6d867fa5217231d` | `cvpn-endpoint-0618ed403092a7d40` |
| Client range | `10.120.0.0/22` | `10.90.0.0/22` |
| Settings | UDP 443, split tunnel, 12-hour sessions | same |
| Sign-in | SAML through IAM Identity Center (application "Custom SAML 2.0 application for Client VPN" in the management account), group `admins` only | same |
| IAM SAML provider | `graspcore-client-vpn-prod` | `graspcore-client-vpn-dev` |
| Server certificate | `vpn.graspcore.com` | `vpn-dev.graspcore.com` |
| Security group | `graspcore-client-vpn-prod-sg` | `graspcore-client-vpn-dev-sg` |
| Rule on the database | the VPN security group is allowed on port 3306 of the RDS security group, **added by hand** (no description on the rule) | same |
| Authorisation rule | the VPC range (`10.110.0.0/16`), group `admins` | `10.100.0.0/16`, group `admins` |
| Connection logs | `graspcore-client-vpn-prod-logs`, 365 days | `graspcore-client-vpn-dev-logs` |
| Associated subnets | one (a data subnet). **Each association is billed hourly** | one |
| Client profile | OpenVPN file (`.ovpn`); download it again from the endpoint in the console | same |

To stop the cost without losing the setup, remove the subnet association and add it again when needed.
On some networks the VPN tunnel needs a smaller MTU for large database transfers (see the release runbook).

## Alerts

| Item | Name |
|---|---|
| SNS topics and email subscriptions | `graspcore-prod-alerts`, `graspcore-dev-alerts` (eu-central-1). The code manages only their access policies. Recipients are to be agreed with GraspCore |
| SNS topic for the CloudFront alarm (prod) | `graspcore-prod-alerts-edge` in **us-east-1** (CloudFront metrics exist only there). Created 22 December 2026. **No email recipient is subscribed yet**, so the alarm cannot notify anyone until one is added (see below). The code manages only its access policy |
| EventBridge rule (prod) | `events-guardduty-high-graspcore-prod` |

### CloudFront 5xx alarm (prod)

The alarm `alarm-cf-media-5xx-graspcore-prod` is defined in `modules/cloudfront-alarms`. The topic was created and
`cloudfront_alarm_sns_topic_arn` is set in `envs/prod/terraform.tfvars`, so the alarm is live in us-east-1.
It only notifies someone once an email subscription exists on the topic. To set it up again, or to add a recipient:

1. Create the topic (skip if it exists) and add the email subscription in **us-east-1** of the prod account (profile `graspcore-prod`):

   ```bash
   export AWS_PROFILE=graspcore-prod
   aws sns create-topic --region us-east-1 --name graspcore-prod-alerts-edge
   aws sns subscribe --region us-east-1 \
     --topic-arn arn:aws:sns:us-east-1:520569937554:graspcore-prod-alerts-edge \
     --protocol email --notification-endpoint <alert-recipient-email>
   ```

   The recipient must click the confirmation link in the email.
2. Check: `aws sns get-topic-attributes --region us-east-1 --topic-arn <arn> --query 'Attributes.SubscriptionsConfirmed'` should be at least 1.
3. If the topic is ever rebuilt, keep `cloudfront_alarm_sns_topic_arn` in `envs/prod/terraform.tfvars` pointing at it, then `tofu plan` and `tofu apply`.

## Security baseline (`scripts/enable-account-security.sh`, prod only)

CloudTrail `cloudtrail-graspcore-prod`, GuardDuty, AWS Config (recorder and `graspcore-*` rules), Security Hub
(FSBP only), and the buckets `s3-cloudtrail-…` and `s3-config-…`. See [SECURITY-POSTURE.md](SECURITY-POSTURE.md).

## Email (Amazon SES), by hand in each account

| Item | Prod | Dev |
|---|---|---|
| Domain identity | `graspcore.com` (Easy DKIM, 2048-bit, signing on) | `dev.graspcore.com` |
| Custom MAIL FROM | `mail.graspcore.com` | `mail.dev.graspcore.com` |
| Sender | `no-reply@graspcore.com` | `no-reply@dev.graspcore.com` |
| Mode | production access (granted) | sandbox: verified recipients only |
| Suppression list | bounces and complaints | same |
| Configuration set | `graspcore-prod`, default for the identity, CloudWatch destination (send, delivery, bounce, complaint) | none |
| Test recipients | verified by hand | verified by hand |

DNS records for DKIM (three CNAMEs), MAIL FROM (MX and TXT) and DMARC are in Cloudflare. Do not delete them.

## GitHub connections (CodeConnections)

| Account | Connection | Note |
|---|---|---|
| Prod | `grac-prod` | repository `BabPlusCo/grac`, branch `main` |
| Dev | `grac-dev` | repository `BabPlusCo/grac`, branch `development`. **A second connection with the same name exists and is unused: remove it** |

A connection must show *Available*. Someone with access to the GitHub organisation must authorise it once.

## Other settings made by hand

- **Secret values** in Secrets Manager (the entries themselves are in the code). `APP_KEY` was **copied from dev to prod**
  and is the key of the previous production system. **Never change it**: stored integration keys and customer
  phone numbers are encrypted with it and could no longer be read.
- **Roles from the organisation and CloudVests access:** `OrganizationAccountAccessRole`, `stacksets-exec-…`,
  `cloudvests-access-role`, `cloudvests-access-integration-role`, `Archmate-Access-11f1-bbd9`, and the IAM Identity
  Center role `AWSReservedSSO_AdministratorAccess_…`.
- **Data:** database content and the objects in the media buckets.

## Outside these accounts

| Item | Where | Note |
|---|---|---|
| DNS zone `graspcore.com` | Cloudflare, managed by GraspCore | apex: flattened CNAME to the prod ALB; `www`: CNAME to the ALB; `media`: CNAME to the media distribution. All **DNS only**. Mail records (Google Workspace) are in the same zone ([DNS.md](DNS.md)) |
| Domain registration | to be confirmed | registrar and expiry date not yet recorded |
| IAM Identity Center, AWS Organizations | management account `880463889833` | provides sign-in to both accounts. Group `admins` has `AdministratorAccess` on all three accounts. SCP `DenyLeaveAndCloseAccount` on the root. Do not disable |
| Previous production hosting | GraspCore | kept for rollback; owner to confirm the retention period |
