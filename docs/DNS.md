# DNS and domain guide

The zone `graspcore.com` is hosted in **Cloudflare** and managed by GraspCore. AWS does not manage it.

## Today

| Name | Type | Target | Proxy |
|---|---|---|---|
| `graspcore.com` (apex) | CNAME (Cloudflare flattens it) | the prod ALB, `alb-graspcore-prod-985659308.eu-central-1.elb.amazonaws.com` | **DNS only** |
| `www` | CNAME | the same ALB | **DNS only** |
| `media` | CNAME | `d1fr9q5qp3qxae.cloudfront.net` (media distribution) | **DNS only** |
| `dev` | CNAME | the dev ALB | DNS only |
| `media.dev` | CNAME | the dev media distribution | DNS only |
| validation CNAMEs for ACM | CNAME | `*.acm-validations.aws.` | DNS only |
| DKIM (three CNAMEs), `mail` MX and TXT, `_dmarc` TXT | | Amazon SES | DNS only |
| apex MX, TXT (SPF) | | company email (Google Workspace) | |

`video.graspcore.com` is on the media certificate but has no record and no distribution yet.

Prod went live on 21 December 2026: GraspCore switched the apex, `www` and `media` records.

## Why DNS only (no Cloudflare proxy)

- The TLS certificates (ACM) and the load balancer with its WAF are on AWS. Proxying would add a second TLS and
  caching layer in front of them.
- The visitor's real IP address reaches the WAF and the application directly.
- No Cloudflare request-size cap applies to uploads (the app accepts up to 110 MB).
- Do not turn the proxy on without talking to CloudVests: it changes certificates, upload limits, visitor IP
  addresses and how the rate limit works.

## Rules for changing records

- Keep the **ACM validation CNAMEs**, or the certificates will not renew (they renew automatically while those
  records exist).
- Keep the **SES records**, or mail stops being signed and can be rejected.
- Use a **60-second TTL** on records that may need a quick rollback. The apex and `www` are at 60 seconds,
  `media` at 300.
- A CNAME cannot sit next to an A or AAAA record of the same name. Edit or delete the old record first.
- The ALB answers only `graspcore.com` and `www.graspcore.com` (and dev's hostnames in dev). Any other host name
  gets a 403, so a new name needs a certificate and an ALB rule: ask CloudVests.

## Rollback of the cutover

The previous records (type, value, proxy setting) were saved by GraspCore before the change. Put them back to send
traffic to the previous hosting. Data created in the new system after the cutover is not copied back.

## Domain registration

The registrar and the expiry date are not recorded yet. Add them here when known.
