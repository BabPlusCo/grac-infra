# Web firewall (WAF): rules and fine-tuning guide

One regional web ACL per environment, attached to the Application Load Balancer:
`waf-regional-graspcore-prod` and `waf-regional-graspcore-dev` (eu-central-1). Settings are in
`envs/<env>/terraform.tfvars`. The media CloudFront distribution has none: it serves only public files.

Because the DNS records are DNS only (no proxy in front), the WAF sees each visitor's real IP address, so the
rate limits are per visitor.

## Current mode: stage 1

Two groups **block** (IP reputation, known bad inputs). Everything else only **counts**: it records what it
matches and blocks nothing. This guide takes the rest to blocking in stages.

> Stage 1 is applied in both dev and prod (verified live on 22 December 2026).
> Check with (use `waf-regional-graspcore-dev` for dev): `aws wafv2 get-web-acl --scope REGIONAL --name waf-regional-graspcore-prod --id <id> --region eu-central-1`
> (`OverrideAction` `None` = the group blocks, `Count` = it only counts).

## Rules, in order

"Target action" is what the rule does once its count setting is switched off.

| Priority | Rule | Mode now | Target action | What it matches |
|---|---|---|---|---|
| 10 | Common rule set | count | block, **with body rules excluded** (stage 3) | general web attacks |
| 20 | Known bad inputs | **block** | block | known exploit strings |
| 30 | SQL injection rule set | count | block (stage 4) | SQL injection |
| 40 | IP reputation list | **block** | block | known malicious and scanning addresses |
| 50 | `rate-limit-per-ip` | count | block (stage 2) | over 2,000 requests per 5 minutes from one IP |

The rate limit is per 5 minutes and per IP address. Many users behind one office address share a limit.
The default action is allow.

## Settings you can change

| Setting in `terraform.tfvars` | Effect |
|---|---|
| `waf_enabled` | `false` removes the web ACL entirely (an emergency measure, not a tuning step) |
| `waf_managed_rule_groups` → `count_override` | `true`: that group only counts. `false`: it blocks |
| `waf_managed_rule_groups` → `excluded_rules` | single rules inside a group that keep counting when the group blocks |
| `waf_rate_limit_count_only` | `true`: the rate rule only counts |
| `waf_rate_limit` | requests per 5 minutes per IP |
| `waf_blocked_ip_addresses` / `waf_allowed_ip_addresses` | permanent block and allow lists (CIDR) |
| `waf_redacted_log_fields` | request fields hidden in the WAF log (`authorization`, `cookie`) |

Apply every change with `tofu apply`. It takes effect within about a minute and restarts nothing.

## Why the body rules need care

This application accepts large uploads (documents, CSV imports, images, and planned videos up to 100 MB), long AI
chat prompts, text that can look like SQL or HTML in customers' knowledge bases, and posts from the embedded chat
widget on customers' websites. These rules would refuse real work, so when the **Common** group is switched to
block (stage 3), list them in `excluded_rules` and keep them counting:

`SizeRestrictions_BODY`, `CrossSiteScripting_BODY`, `GenericLFI_BODY`, `GenericRFI_BODY`,
`EC2MetaDataSSRF_BODY`.

`NoUserAgent_HEADER` should also stay in count if webhooks or integrations may send no user agent. The
**SQL injection** group is stage 4 because customer text may contain SQL words.

Example of the setting at stage 3:

```hcl
{
  name           = "AWSManagedRulesCommonRuleSet"
  vendor_name    = "AWS"
  priority       = 10
  count_override = false
  excluded_rules = ["SizeRestrictions_BODY", "CrossSiteScripting_BODY", "GenericLFI_BODY",
                    "GenericRFI_BODY", "EC2MetaDataSSRF_BODY", "NoUserAgent_HEADER"]
}
```

## Fine-tuning

### Stage 0: collect real traffic (at least one week)

Ask the application team to use every feature with real data: sign-in and password reset, AI settings, Google
connection and import, logo and media upload, document upload (including a large file), CSV import, the chat and
the embedded widget on a customer site, email notifications, and checkout and payment callbacks if they are used.

### Review the matches

The WAF log is a CloudWatch Logs group, `aws-waf-logs-waf-regional-graspcore-prod`, kept 365 days. Use Logs
Insights (CloudWatch console, or the CLI):

```bash
export AWS_PROFILE=graspcore-prod AWS_REGION=eu-central-1
G=aws-waf-logs-waf-regional-graspcore-prod

# requests matched by rule group, last 3 days
Q='fields nonTerminatingMatchingRules.0.ruleId as grp | filter ispresent(grp) | stats count(*) as n by grp | sort n desc'
ID=$(aws logs start-query --log-group-name $G --start-time $(( $(date +%s)-259200 )) --end-time $(date +%s) \
      --query-string "$Q" --query queryId --output text)
sleep 10; aws logs get-query-results --query-id $ID

# which paths matched one group (change the name)
Q='fields httpRequest.httpMethod as m, httpRequest.uri as uri, nonTerminatingMatchingRules.0.ruleId as grp
   | filter grp = "AWSManagedRulesCommonRuleSet" | stats count(*) as n by m, uri | sort n desc | limit 30'
```

The log holds IP addresses and URLs: do not copy it elsewhere.

For each rule, decide whether the matches are attacks or real use:

| Signs of an attack | Signs of real use |
|---|---|
| paths the application does not have (`/.env`, `/wp-login.php`, `/xmlrpc.php`, `/actuator`) | application paths, after a sign-in |
| many probes from one address in seconds | the same address loading pages, scripts and styles |
| unfamiliar hosting networks and countries | customer offices, the chat widget on customer sites, Google or payment callbacks |

Real use matched by a rule: add the rule to `excluded_rules`, or raise the limit.

### Stages for switching to block

Do one stage at a time and watch for at least three days before the next.

| Stage | Change | What starts blocking |
|---|---|---|
| 1 (configured) | `count_override = false` on **Known bad inputs** and **IP reputation** | known exploit strings and known bad addresses |
| 2 | `waf_rate_limit_count_only = false` | the general rate limit |
| 3 | `count_override = false` on the **Common** group, with the `excluded_rules` above | general web attacks (body rules still count) |
| 4 | `count_override = false` on the **SQL injection** group | SQL injection in query strings, paths and cookies |

### After each stage

- Test the Stage 0 list again, including an upload close to the size limit.
- Check the blocked requests in the log for real users.
- Expect `alarm-waf-blocked-spike` emails when scanners are blocked (it fires above 1,000 blocked requests in 5
  minutes). Once you know the normal level, raise the threshold (`waf_blocked_requests_threshold` in
  `modules/observability/variables.tf`).

## A real user is blocked

1. Find the request in the log and note the rule.
2. Fix it and apply:
   - a managed rule: add its name to that group's `excluded_rules`;
   - the rate limit: raise `waf_rate_limit`, or add the user's address to `waf_allowed_ip_addresses`.
3. Emergency: set `count_override = true` on the group that blocks, and apply. `waf_enabled = false` removes
   the whole ACL.

## Traffic seen so far (19 to 22 December 2026, first days after go-live)

Counts from the WAF metrics over three days: about 4,300 requests allowed, about 1,700 counted, none blocked.

- Counted by group: known bad inputs about 600, common about 580, IP reputation about 510, SQL injection 1.
- The top matches were all scanners: `/.env.backup`, `/.env.bak`, `/actuator/health`, `/xmlrpc.php`,
  `/developmentserver/metadatauploader`. No application path was among the top matches.
- Real user traffic was light, so the common and SQL injection groups are **not proven** against real use.

## Not used, and why

| Rule set | Reason |
|---|---|
| Anonymous IP list | would block users on VPNs or cloud desktops |
| Bot Control | extra monthly cost; needs tuning for search engines and the chat widget |
| Admin protection | would block admin paths the application uses |
| PHP application rule set | candidate for later: the application is PHP, but body matching could hit customer text. Test in count mode first |
| WordPress, Linux sets | not applicable |
