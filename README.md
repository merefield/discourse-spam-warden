# Discourse Spam Warden

Explainable Stop Forum Spam reputation checks, account risk dashboards and moderation
workflows for Discourse. The free plugin also supports individually approved reports
of locally confirmed spam back to Stop Forum Spam. Licensed under GPLv2.

## Why use it?

Spam Warden brings external reputation and activity on your own forum together in
one place, so staff can see why an account needs attention and decide what to do.

- **Understand the evidence.** Inspect the reports, their recency, reading activity
  and confirmed spam history behind a score instead of acting on an unexplained label.
- **Choose how much to automate.** Start by observing, move qualifying accounts into
  the existing staff review queue, or enable automatic silencing under stricter rules.
- **Keep moderation in Discourse.** Open an account assessment directly from the admin
  user list, review the evidence and manage exemptions alongside familiar staff tools.
- **Use existing AI findings.** See AI classifications alongside human review outcomes,
  coordinate pending reviews and report human-confirmed spam without extra model calls.
- **Contribute useful data back.** Report independently confirmed spam to Stop Forum
  Spam after reviewing exactly what will be shared. Individual reporting and its
  safeguards are included free.

It complements Discourse's existing anti-spam controls. The aim is to help staff
prioritize accounts and make informed decisions, while keeping the difference
between suspicion, confirmed spam and an action taken explicit.

## Features

- Background registration checks, an optional delayed recheck and manual account checks.
- Email and public registration IP reputation, with optional username evidence.
- An expandable admin user dashboard showing evidence, score breakdown, activity,
  moderation history and action taken.
- A compact Spam Warden column on the admin user list, linking directly to the expanded
  dashboard. Missing assessments show grey N/A; exemptions show a labelled blue override.
- Configurable per-report weights and caps, a reading adjustment, capped posting
  signals, and a separate contribution for staff-confirmed spam.
- Shared-IP scoring and an admin-only Related accounts card with score explanations
  and moderation status.
- Observe, Review and Protect modes using Discourse's existing moderation tools,
  with an optional staff monitoring group.
- Admin-approved spam reporting with an exact-data confirmation dialog, duplicate
  protection, conservative delivery recovery and submission history.

Scores are rule-based indicators, not probabilities. Zero does not guarantee safety;
reputation matches and lack of reading are signals, not proof of spam.

## Installation and setup

Existing installations switching to the `discourse-spam-warden` plugin
directory should follow the [upgrade instructions](docs/rename-upgrade.md) for
the maintenance window and post-deployment migrations.

Follow [Discourse's plugin installation guide](https://meta.discourse.org/t/install-plugins-in-discourse/19157)
using `https://github.com/merefield/discourse-spam-warden.git`. Installation or upgrade
requires the plugin migrations and a restart/rebuild of the application and background workers.

Open **Admin → Plugins → Spam Warden**. Enable `spam_warden_enabled` and start with
`spam_warden_mode` set to `observe`. Checks default off. **Reputation lookups need no API key.**
Email and IP lookups default on; username lookup defaults off. The delayed recheck
is 24 hours by default; set `spam_warden_recheck_hours` to zero to disable it.

| Mode | Behaviour |
| --- | --- |
| Observe | Records evidence without queuing reviews or imposing restrictions. |
| Review | Adds qualifying accounts to the staff review queue without automatic silencing. |
| Protect | Automatically silences only when strict external-reputation rules permit it; other qualifying accounts go to review. |

The conservative preset requires strong, recent email and IP evidence for automatic
silencing; balanced permits strong, recent email evidence alone. IP-only, username-only
and local signals never authorize automatic silencing. Manual checks never automatically
silence. Scores do not replace these eligibility rules.

Background checks run asynchronously. Keep Discourse's existing rate limits and
moderation controls in place to protect against a first spam post. Provider outages
cannot trigger automatic silencing. Ordinary automatic checks cover accounts up to
seven days old at trust levels 0–1. Manual checks, shared-IP refreshes and eligible
staff monitoring activity can cover older or higher-trust accounts. Staff and
explicitly exempt accounts are excluded from checks.

## Scoring

Email reports contribute 8 points each (cap 60); registration IP reports contribute
3 points each (cap 30). Each identifier receives full weight if last reported within
7 days, half within 30 days, and zero beyond 30 days or without a valid date. Counts
are cumulative; the latest report date does not date every report.

Posting signals, shared-IP points and optional extension contributions share the
local cap. Reading adjusts the total of external reputation and capped local points
once, with a minimum of zero. Staff-confirmed spam then adds 85 points per post.
The final score is capped at 100. Weights and caps are configurable. Moderation
actions follow separate rules. Username and automated AI spam findings add no points.

The account dashboard places a succinct saved-score explanation above a compact
calculation column and separate evidence cards. It stacks on smaller screens, with
methodology expandable and account actions directly below the Spam Warden header.
At wide container sizes, the risk score and breakdown boxes align in one column.
Saved assessments keep their original scores and weights. Older records can show
a legacy breakdown. Recheck an account to apply the current scoring rules.

See [external scoring and upgrade details](docs/external-scoring.md),
[reading activity](docs/engagement-assessment.md), [local signals](docs/local-signals.md)
and [status design](docs/status-design.md).

## Shared-IP account groups

A shared registration or access IP adds 15 points once to every non-exempt,
non-staff account in that direct IP group when any member independently scores
at least 30. The suspicious member receives the same adjustment. Independent
scores exclude both this adjustment and Stop Forum Spam IP points: related
accounts cannot recursively make each other suspicious. The contribution shares
the local-signals cap and never authorizes automatic silence.

`spam_warden_shared_ip_points` controls the contribution (0 disables it),
`spam_warden_shared_ip_suspicion_threshold` controls qualification, and
`spam_warden_shared_ip_days` defaults to 30. Matches use recent registrations,
latest observed access, and Discourse's retained IP history; that history is
limited, not a complete access log. Only the newest recent assessment qualifies
an account. Staff and explicitly allowed accounts neither qualify nor receive
this factor. Ordinary checks queue batched background refreshes of direct peers,
including older accounts. Existing accounts are evaluated as checks run; installing
this feature does not immediately scan the entire user table. Shared-IP refreshes
use the normal cached reputation lookup. They neither schedule further peer
refreshes nor automatically silence users.
The score snapshot stores counts and settings, not raw IPs. The admin-only
Related accounts card reads current connections from core records on demand,
with paginated account links, independent scores, connection types and expandable
IP/date evidence. Live relationships are explicitly separate from saved score
points. Registration, latest-address and retained-history dates are labelled;
latest-address timestamps are account activity, not a verified IP observation.
Refresh connections never performs an external lookup. Staff and exempt accounts
are excluded from the list. No browser fingerprint or session token is stored.

For peers that meet the independent threshold, the card lists the score inputs
from their latest eligible scan. Current silences and suspensions are shown as
context, alongside the last recorded sample of staff-confirmed spam posts.
Restrictions alone add no points.

## Staff monitoring group

Set `spam_warden_monitoring_group` to a staff-managed Discourse group to review
eligible public posting and moderation activity by its members, regardless of
age or trust level. Staff, non-human accounts and allowed accounts remain exempt.
Posts in private messages and restricted categories do not trigger a check on
creation. The group is unset by default.

Observe mode records the review decision without queuing it. Review and Protect
mode queue the account for staff review. Monitoring adds no points and the
monitored activity check takes no automatic moderation action. Staff can dismiss
reviews prompted solely by group membership. Leaving the group
removes the monitoring rule on the next check.

## AI classifier integration

The free plugin optionally shows saved AI spam findings, human review outcomes and
post/review links on the account dashboard. It reuses pending AI reviews and consolidates
duplicate account reviews. `spam_warden_ai_integration` defaults on and works with Discourse AI or a registered classifier extension.
AI classifications add no risk points; human-confirmed spam uses the existing rule.
Confirmed findings link to the existing, explicitly approved account reporting preview.
Base reads saved results without making model calls. See [AI integration](docs/ai-integration.md)
and the [classifier extension interface](docs/classifier-integration.md).

## Reporting confirmed spam

Reporting has separate controls: enable `spam_warden_submissions_enabled` and configure
the secret `spam_warden_submission_api_key`, available from
[Stop Forum Spam’s API key registration page](https://www.stopforumspam.com/signup).
Reporting, retained evidence and recovery
remain accessible when lookups are disabled.

Open a user's Spam Warden dashboard and choose **Preview report**. The confirmation
dialog shows the destination, exact identifiers and evidence. The admin must explicitly
agree before submitting. Eligibility requires independently staff-confirmed spam in a
public topic; suspicious registrations and high scores alone do not qualify.

After approval, the dashboard shows **Queued**. Click **Refresh submission status** to
retrieve the result without reloading the page. The plugin recognises both JSON success
and the provider’s documented empty HTTP 200 success response. Submission history
shows the approving admin’s current username linked to their admin page, with an ID
fallback for deleted accounts. Uncertain deliveries are never blindly retried; existing
uncertain records are not automatically reclassified after upgrading. Review and Protect
modes do not automatically submit reports.

See [reporting setup, safeguards, retention and recovery](docs/submissions.md).

## Permissions and privacy

Admin dashboards, user-list summaries, settings, reporting and persistent exemptions
are admin-only. Moderators can view review evidence and take actions permitted by
Discourse's normal moderation permissions.

Enabled reputation lookups send the selected identifiers to Stop Forum Spam. Reporting
sends the approved identifiers and evidence, which the provider may publish. The API key
stays server-side. Scan records store normalized evidence; lookup cache keys hash inputs.
Submission records store internal IDs, a payload hash, status and history without raw
email, IP, post content or credentials.

Account deletion and anonymization remove plugin records. Submission records otherwise
remain independently of scan retention to prevent duplicate reports. Local removal or an
exemption does not retract a report already sent to Stop Forum Spam.

**Allow this account** grants an exemption and only reverses a silence still owned by
Spam Warden. Independent staff silences and suspensions are preserved. Removing an
exemption does not immediately reenforce an old decision.

## Core integration and development

The plugin runs against upstream Discourse without core patches. It uses the plugin API,
admin outlets, core reviewables and reloadable extensions to batch-load saved evidence.
Browsing the user list does not call Stop Forum Spam. See the [integration audit](docs/core-integration-audit.md).

GitHub Actions uses Discourse's standard reusable plugin workflow against upstream
`latest`, covering lint, backend, frontend, system and model annotations.

```sh
LOAD_PLUGINS=1 bin/rspec plugins/discourse-spam-warden/spec
bin/qunit --standalone --target discourse-spam-warden
```

Run these from a Discourse checkout with the plugin installed. Provider requests in tests
are mocked; tests do not submit real reports. The development repositories can be symlinked
from `~/code` into `~/discourse/plugins`. Unrelated installed plugins may require an isolated
test checkout to avoid dependency conflicts.

## Base and Pro

The free, GPLv2 Base plugin works on its own. The optional Pro extension
installs alongside Base and adds the features in the Pro column.

| Feature | Base plugin | Pro extension |
| --- | --- | --- |
| Stop Forum Spam reputation checks and delayed rechecks | Included | — |
| Account risk dashboards, admin user-list scores and exemptions | Included | — |
| Reading activity, posting signals and staff-confirmed spam history | Included | — |
| Shared-IP scoring and related-account evidence | Included | — |
| Observe, Review and Protect modes, plus an optional staff monitoring group | Included | — |
| Display and coordination of saved AI spam findings | Included | — |
| Admin-approved reports of confirmed spam to Stop Forum Spam | Included | — |
| System One spam detection for new users’ posts | — | Included |
| Experimental AI-style analysis and dedicated staff reviews | — | Included |
| Optional member flags for suspected AI-generated content and staff review history | — | Included |

### How to get Pro

Spam Warden Pro requires an active [monthly sponsorship on GitHub](https://github.com/sponsors/merefield).

- Individuals and independent communities qualify at **Bronze ($7/month)** or above.
- Businesses and institutions need **Silver ($40/month)** or above.

If you represent a **business or institution** or sponsor through a GitHub
organisation, please [contact me](https://meta.discourse.org/u/merefield) by private message on
Discourse Meta. Include your organisation’s name and the GitHub username to invite.

Once you have access, install [Spam Warden Pro](https://github.com/merefield-pro-extensions/discourse-spam-warden-pro-ext)
from the private repository alongside the free Base plugin. Configure a TypeSafe
API key to run the classifiers. Discourse AI is optional.
