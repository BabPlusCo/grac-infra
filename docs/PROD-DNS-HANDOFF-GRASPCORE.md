# GraspCore production go-live: DNS hand-off

For: the GraspCore team (they manage the DNS in Cloudflare).
From: CloudVests.

The production environment on AWS is built, loaded with the agreed data and
tested. **DNS is the last step.** Until you change the records below, the live
site is untouched. After you change them, `graspcore.com` is served from AWS.

## What we have finished before sending you this

| Item | State |
|---|---|
| Production servers, database, cache, storage | Ready |
| Application deployed from the `main` branch | Ready |
| Data | A copy of the current **dev** database and media files |
| HTTPS certificates (`graspcore.com`, `www.graspcore.com`, `media.graspcore.com`) | Issued, valid until June 2027 |
| Email (Amazon SES, sender `no-reply@graspcore.com`) | Verified, production access granted |
| Tests against the production servers before DNS | Passed (login, uploads, media, email, background jobs) |

## Records to create or change

All three records are **DNS only** (grey cloud, proxy OFF). The certificates
and the load balancer are on AWS, so Cloudflare must not proxy these names.

| # | Name | Type | Value | Proxy | TTL |
|---|---|---|---|---|---|
| 1 | `graspcore.com` (apex, `@`) | CNAME (Cloudflare flattens it) | `alb-graspcore-prod-985659308.eu-central-1.elb.amazonaws.com` | **DNS only** | 60 s |
| 2 | `www` | CNAME | `alb-graspcore-prod-985659308.eu-central-1.elb.amazonaws.com` | **DNS only** | 60 s |
| 3 | `media` | CNAME | `d1fr9q5qp3qxae.cloudfront.net` | **DNS only** | 300 s |

Notes:
- **Records 1 and 2 replace the existing records** for those names. Cloudflare
  does not allow a CNAME next to an A or AAAA record for the same name, so edit
  or delete the old record first. Do not leave both.
- **Record 3 is a new name** and does not affect the current site. You may add
  it any time before the cutover, and doing it a day early is fine. It carries
  the images and uploaded files.
- Do **not** create `video.graspcore.com` yet. Video is not part of this release.
- If a Cloudflare redirect rule, page rule or Worker handles `graspcore.com`
  or `www` today (for example `www` to the apex), it stops applying once the
  record is DNS only. The application answers on both names. Tell us if you
  want one name to redirect to the other, and we will arrange it on the AWS
  side.

## Records that must NOT be touched

| Records | Why |
|---|---|
| The certificate validation CNAMEs (names beginning `_`, ending in `.acm-validations.aws.`) | AWS uses them to renew the certificates automatically |
| The three DKIM CNAMEs (`<token>._domainkey`), the `mail` MX and TXT records, and the `_dmarc` TXT record | Email sending and authentication |
| The apex MX and TXT records (Google Workspace and SPF) | Your company email |
| `dev` and `media.dev` | The development environment |

## Before the change

1. **No waiting period is needed.** The current records have a TTL of 300
   seconds (5 minutes), so resolvers drop the old answer within 5 minutes of
   the change. Set the TTL of the **new** records to 60 seconds when you
   create them (see the table above). That is what makes a rollback fast.
2. **Before you change anything:** write down the **current** values of both
   records (type, value, proxy on or off). You need them for the rollback.

   | Name | Current type | Current value | Proxy |
   |---|---|---|---|
   | `graspcore.com` | | | |
   | `www` | | | |

3. **Agree a time window with CloudVests.** Someone from CloudVests should be
   online while you switch.
4. Please also check on your side (CloudVests cannot):
   - Google OAuth (for Google sign-in or integrations): the authorised
     redirect URIs and origins include `https://graspcore.com`.
   - Any places that still point to the dev address, such as the embedded chat
     widget code on customer websites, webhooks, or allow-lists.
   - The data in the new system is the **dev** data. Anything created in the
     old system after the dev copy was taken will not be there.

## The change (in this order)

1. Add or confirm record 3 (`media`).
2. Change record 1 (`graspcore.com`) to the CNAME above, proxy **off**.
3. Change record 2 (`www`), proxy **off**.
4. Tell CloudVests. They start the checks.

## Checks after the change

From any machine (replace nothing, these names are final):

```bash
dig +short graspcore.com
dig +short www.graspcore.com
dig +short media.graspcore.com
curl -sI https://graspcore.com/up        | head -1   # HTTP/2 200
curl -sI https://www.graspcore.com/      | head -1   # HTTP/2 200
curl -sI http://graspcore.com/           | head -2   # 301 redirect to https
```

In a browser, open https://graspcore.com and check:
- the padlock shows a valid certificate,
- login works,
- images in the media center load,
- an email from the system arrives from `no-reply@graspcore.com`.

DNS caches may take a few minutes (up to the old TTL) to catch up. If you
still see the old site, try a private window or another network.

## Rollback

If CloudVests and GraspCore agree to roll back:
1. Put the **previous** records for `graspcore.com` and `www` back, with the
   same proxy setting as before (you saved them above).
2. Leave `media` in place.

It takes effect within about a minute because of the 60-second TTL on the new records. The AWS
environment stays up and is not deleted.

Important: anything users create in the new system after the change stays
there and is **not** copied back to the old system. Agree a rollback deadline
with CloudVests before the change.

## After go-live

- Keep the old origin untouched for at least 1 to 2 weeks.
- When the new site is stable, raise the TTLs on `graspcore.com` and `www`
  (for example to 300 s or higher).
- Do not turn the Cloudflare proxy on for these names without talking to
  CloudVests first. It changes how certificates, upload limits and visitor IP
  addresses behave.
- Report problems to CloudVests with the time, the page, and a screenshot.

## Contact

CloudVests: use the usual channel. Mention "GraspCore prod go-live".
