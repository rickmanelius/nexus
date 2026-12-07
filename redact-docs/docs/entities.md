# Redacting company, client, product and project names

Contracts, board packs, vendor emails and sales notes are usually about companies, clients, products and projects. The built-in `ORGANIZATION` class catches organizations tied to a person, while a profile gives you deterministic redaction for every company, client, vendor, product, project and domain you care about.

Every profile below works with `redact-docs 1.1.0`. Save one at `~/.config/nexus-redact/profiles/<name>.json` (the file name must match the `"name"` field) and pass it with `[profile=...]`:

```sh
nexus run --no-daemon --no-sandbox redact-docs:1.1.0 -p "[profile=client-list] @$PWD/document.pdf" > cleaned.md
```

All names below are fictitious. Every output block comes from running `redact-docs 1.1.0` with all three layers (`rules`, `classifier`, `llm`).

## 1. A known list of names

Put every company, client or partner you want removed in `deny`, attached to a custom class with `"match": "casefold"`:

```json
{
  "name": "client-list",
  "base": "strict",
  "classes": [
    {"id": "CLIENT", "tag": "CLIENT", "tier": "A", "name": "Client", "match": "casefold"}
  ],
  "deny": [
    {"class": "CLIENT", "term": "Acme Widgets, Inc."},
    {"class": "CLIENT", "term": "Acme Widgets"},
    {"class": "CLIENT", "term": "Acme"},
    {"class": "CLIENT", "term": "AWI"},
    {"class": "CLIENT", "term": "Widgets Corp"}
  ]
}
```

### Why a custom `casefold` class is safer than `ORGANIZATION`

Each class has a `match` mode that controls how `deny` terms, propagation and placeholder keys match text:

| `match` mode | How it matches | Good for |
|---|---|---|
| `"casefold"` | Case-insensitive, tolerates whitespace and line breaks | Companies, clients, products, projects, domains |
| `"text"` (default) | Case-sensitive, tolerates whitespace and line breaks | Exact-case codes (`ORGANIZATION` uses this) |
| `"name"` | Case-sensitive for one word, case-insensitive for multiple words | Person names |
| `"digits"` | Matches digit runs regardless of separators | Account, phone and ID numbers |

Because `ORGANIZATION` uses `"match": "text"`, putting `"Acme Widgets"` in `deny` on `ORGANIZATION` catches `Acme Widgets` and misses `ACME WIDGETS`. A custom class with `"match": "casefold"` catches every casing (`Acme Widgets`, `ACME WIDGETS`, `acme widgets`).

### Aliases, suffixes and placeholders

List every alias, short form, ticker and former name as its own `deny` entry. Denying `"Acme Widgets"` will miss `"Acme"`, `"AWI"` and `"Widgets Corp"`.

Legal suffixes behave the same way. Denying `"Acme Widgets"` alone turns `Acme Widgets, Inc.` into `[CLIENT_1], Inc.` because `, Inc.` sits outside the match. List `"Acme Widgets, Inc."` alongside `"Acme Widgets"`: when two spans overlap, the longest match wins, so the full legal name becomes one placeholder. At the end of a sentence, `"Acme Widgets, Inc."` absorbs the trailing period; list `"Acme Widgets, Inc"` without the dot if you want sentence periods left in place.

Placeholders are numbered per normalized value, so `"Acme Widgets, Inc."`, `"ACME WIDGETS"` and `"Acme"` each get their own number (`[CLIENT_1]`, `[CLIENT_2]`, `[CLIENT_3]`).

Sample input:

```text
Signed with Acme Widgets, Inc. on March 4, 2026.
ACME WIDGETS confirmed delivery, and Acme signed off on the revised fee.
Former filings list the entity as Widgets Corp (ticker: AWI).
```

Output:

```text
redact-docs 1.1.0 | profile client-list | layers rules, classifier, llm | local only

Signed with [CLIENT_1] on [DATE_1].
[CLIENT_2] confirmed delivery, and [CLIENT_3] signed off on the revised fee.
Former filings list the entity as [CLIENT_4] (ticker: [CLIENT_5]).

## PII replaced

| Placeholder | PII class | Tier | Distinct values | Occurrences | Caught by |
|---|---|---|---|---|---|
| `[DATE_n]` | Date linked to a person | A | 1 | 1 | rules |
| `[CLIENT_n]` | Client | A | 5 | 5 | rules |
```

## 2. A placeholder per kind

When a document mixes clients, vendors, products and internal projects, define one class per kind so the cleaned text still shows which role each entity played (`[CLIENT_1]` vs `[VENDOR_1]`):

```json
{
  "name": "deal-review",
  "base": "strict",
  "classes": [
    {"id": "CLIENT", "tag": "CLIENT", "tier": "A", "name": "Client", "match": "casefold"},
    {"id": "VENDOR", "tag": "VENDOR", "tier": "A", "name": "Vendor", "match": "casefold"},
    {"id": "PRODUCT", "tag": "PRODUCT", "tier": "B", "name": "Product", "match": "casefold"},
    {"id": "PROJECT", "tag": "PROJECT", "tier": "B", "name": "Project", "match": "casefold"}
  ],
  "deny": [
    {"class": "CLIENT", "term": "Harborview Logistics"},
    {"class": "VENDOR", "term": "Kestrel Cloud"},
    {"class": "PRODUCT", "term": "LedgerFlow"},
    {"class": "PROJECT", "term": "Bluebird"}
  ]
}
```

Each entry in `classes` follows a few rules:

- `id` and `tag` must use upper-case letters, digits and underscores (`^[A-Z][A-Z0-9_]*$`), and both must be unique across built-in and custom classes. `tag` sets the placeholder (`[VENDOR_1]`).
- `name` is the label shown in the summary table.
- `tier` is `"A"` or `"B"` (defaults to `"A"`). Pick Tier A for primary entities that can never be turned off in `disable`; pick Tier B for secondary context entities (such as internal product or project names) that you want separated in the summary table or able to be disabled.
- `propagate` defaults to `true`, so every occurrence of a matched value gets the same placeholder.
- Custom classes run in the `rules` layer only (`deny` and `patterns`). They do not add labels to the classifier or the LLM.

Sample input:

```text
Harborview Logistics licensed LedgerFlow from Kestrel Cloud for project BLUEBIRD.
Kestrel Cloud handles support while Harborview Logistics owns the rollout.
```

Output:

```text
redact-docs 1.1.0 | profile deal-review | layers rules, classifier, llm | local only

[CLIENT_1] licensed [PRODUCT_1] from [VENDOR_1] for project [PROJECT_1].
[VENDOR_1] handles support while [CLIENT_1] owns the rollout.

## PII replaced

| Placeholder | PII class | Tier | Distinct values | Occurrences | Caught by |
|---|---|---|---|---|---|
| `[CLIENT_n]` | Client | A | 1 | 2 | rules |
| `[VENDOR_n]` | Vendor | A | 1 | 2 | rules |
| `[PRODUCT_n]` | Product | B | 1 | 1 | rules |
| `[PROJECT_n]` | Project | B | 1 | 1 | rules |
```

## 3. Names with a pattern

Matter numbers, contract IDs and structured codenames can be caught by shape with `patterns`, without listing every value ahead of time:

```json
{
  "name": "matter-codes",
  "base": "strict",
  "classes": [
    {"id": "MATTER", "tag": "MATTER", "tier": "A", "name": "Matter or contract ID", "match": "casefold"},
    {"id": "CODENAME", "tag": "CODENAME", "tier": "A", "name": "Project codename", "match": "casefold"}
  ],
  "patterns": [
    {"class": "MATTER", "regex": "\\b(?:MAT|CTR)-\\d{4}-\\d{4}\\b"},
    {"class": "CODENAME", "regex": "\\b[A-Z][A-Z0-9-]{2,}\\b", "label": "(?:codename|project)[:\\s]+$"}
  ]
}
```

`regex` is a Python regular expression (double every backslash in JSON, such as `\\d` and `\\b`). Matching is case-sensitive by default; start the expression with `(?i)` for case-insensitive matching.

`label` is optional. When present, `redact-docs` compiles it case-insensitively and searches the 64 characters before the value. End `label` with `$` (as in `(?:codename|project)[:\\s]+$`) so the label must sit right before the match instead of matching anywhere earlier in that 64-character window. Because `propagate` defaults to `true`, a codename caught next to `project` or `codename:` is also replaced wherever it appears later on its own.

Sample input:

```text
File MAT-2026-0418 covers contract CTR-2026-0092.
We closed project BLUEBIRD and opened codename: FALCON-9.
BLUEBIRD staffing is complete.
```

Output:

```text
redact-docs 1.1.0 | profile matter-codes | layers rules, classifier, llm | local only

File [MATTER_1] covers contract [MATTER_2].
We closed project [CODENAME_1] and opened codename: [CODENAME_2].
[CODENAME_1] staffing is complete.

## PII replaced

| Placeholder | PII class | Tier | Distinct values | Occurrences | Caught by |
|---|---|---|---|---|---|
| `[MATTER_n]` | Matter or contract ID | A | 2 | 2 | rules |
| `[CODENAME_n]` | Project codename | A | 2 | 3 | rules |
```

## 4. Names to keep

Use `allow` for your own firm, regulators, public agencies or any organization the reader still needs to see:

```json
{
  "name": "keep-firm",
  "base": "strict",
  "classes": [
    {"id": "CLIENT", "tag": "CLIENT", "tier": "A", "name": "Client", "match": "casefold"}
  ],
  "deny": [
    {"class": "CLIENT", "term": "Acme Widgets, Inc"},
    {"class": "CLIENT", "term": "Acme Widgets"}
  ],
  "allow": [
    "Northstar Advisory",
    "SEC",
    "FINRA"
  ]
}
```

After each layer merges spans, any span matching an `allow` entry is dropped and skipped during propagation. That means `allow` wins over `deny`, `patterns`, the classifier and the LLM.

Matching is case-insensitive and ignores whitespace, so `"Northstar Advisory"` keeps `Northstar Advisory`, `NORTHSTAR ADVISORY` and a line-wrapped `Northstar\nAdvisory`. `allow` compares the entire matched span. If a model flags `Northstar Advisory, LLP` as one span (or flags `LLP` on its own) and `allow` lists only `"Northstar Advisory"`, the longer span or suffix will still be redacted. Add each form you want kept and check the result on a real sample.

Sample input:

```text
Northstar Advisory prepared this memo for Acme Widgets, Inc.
Northstar Advisory reviewed the SEC and FINRA filings with Acme Widgets.
```

Output:

```text
redact-docs 1.1.0 | profile keep-firm | layers rules, classifier, llm | local only

Northstar Advisory prepared this memo for [CLIENT_1].
Northstar Advisory reviewed the SEC and FINRA filings with [CLIENT_2].

## PII replaced

| Placeholder | PII class | Tier | Distinct values | Occurrences | Caught by |
|---|---|---|---|---|---|
| `[CLIENT_n]` | Client | A | 2 | 2 | rules |
```

## 5. Domains and emails

Email addresses (`legal@acmewidgets.com`) are always caught by the built-in `EMAIL` rule, and full URLs (`https://...` or `www....`) are caught by `URL`. Bare domains (`acmewidgets.com`, `portal.acmewidgets.com`) slip past the `URL` rule because it requires `http://`, `https://` or `www.`.

List each bare domain in `deny`, and add a case-insensitive pattern if the company uses subdomains such as `portal.` or `app.`:

```json
{
  "name": "entity-domains",
  "base": "strict",
  "classes": [
    {"id": "CLIENT", "tag": "CLIENT", "tier": "A", "name": "Client", "match": "casefold"},
    {"id": "DOMAIN", "tag": "DOMAIN", "tier": "A", "name": "Company domain", "match": "casefold"}
  ],
  "deny": [
    {"class": "CLIENT", "term": "Acme Widgets"},
    {"class": "DOMAIN", "term": "acmewidgets.com"}
  ],
  "patterns": [
    {"class": "DOMAIN", "regex": "(?i)\\b(?:[a-z0-9-]+\\.)+acmewidgets\\.com\\b"}
  ]
}
```

Because longest matches win during span merging, full emails stay `[EMAIL_n]` and full URLs stay `[URL_n]`, while bare domains and subdomains become `[DOMAIN_n]`.

Sample input:

```text
Contact legal@acmewidgets.com or check https://status.acmewidgets.com/uptime.
Acme Widgets hosts documentation at acmewidgets.com and portal.acmewidgets.com.
```

Output:

```text
redact-docs 1.1.0 | profile entity-domains | layers rules, classifier, llm | local only

Contact [EMAIL_1] or check [URL_1].
[CLIENT_1] hosts documentation at [DOMAIN_1] and [DOMAIN_2].

## PII replaced

| Placeholder | PII class | Tier | Distinct values | Occurrences | Caught by |
|---|---|---|---|---|---|
| `[EMAIL_n]` | Email address | A | 1 | 1 | rules |
| `[URL_n]` | Web address | A | 1 | 1 | rules |
| `[CLIENT_n]` | Client | A | 1 | 1 | rules |
| `[DOMAIN_n]` | Company domain | A | 2 | 2 | rules |
```

## 6. Checking the result

Check every cleaned document before sharing it:

1. **Read the `## PII replaced` table.** Confirm your custom classes appear with the expected counts. `Caught by: rules` means your profile caught the values deterministically. Anything showing `classifier` or `llm` without `rules` came from a model alone; add it to `deny` if you want guaranteed coverage across runs.
2. **Run with `[verbose]` while tuning.** Progress counts print to stderr without any document text:

   ```sh
   nexus run --no-daemon --no-sandbox redact-docs:1.1.0 \
     -p "[verbose] [profile=deal-review] @$PWD/contract.pdf" > cleaned.md
   ```

   Stderr looks like:

   ```text
   [redact] converting
   [redact] rules: 4 spans
   [redact] classifier: 0 spans
   [redact] llm: 0 spans
   ```

3. **Search the cleaned file for every name, alias, abbreviation, former name and domain:**

   ```sh
   grep -inE 'acme|widgets|awi|bluebird|acmewidgets' cleaned.md
   ```

   Empty output means none of those strings remain.
4. **Pick neutral profile names.** Line 1 of the report prints `profile <name>`, so use names like `deal-01` or `board-pack` instead of a client's real name.

## 7. Limits

### Rules layer probes

These probes show what the rules layer alone catches and leaves behind:

| Text | Profile rule | Result |
|---|---|---|
| `Signed with Acme Widgets today.` | `deny` `Acme Widgets` on `ORGANIZATION` | Redacted (`[ORG_1]`) |
| `Signed with ACME WIDGETS today.` | `deny` `Acme Widgets` on `ORGANIZATION` | **Not redacted**: `ORGANIZATION` uses `"match": "text"` (case-sensitive) |
| `Acme agreed` | `deny` `Acme Widgets` on `ORGANIZATION` | **Not redacted**: each alias and short form needs its own entry |
| `Acme Widgets, Inc. agreed` | `deny` `Acme Widgets` on `ORGANIZATION` | `[ORG_1], Inc. agreed`: `, Inc.` stays unless `"Acme Widgets, Inc."` is also denied |
| `visit acmewidgets.com` | `strict` URL rule | **Not redacted**: the URL rule needs `http://`, `https://` or `www.` |
| `project BLUEBIRD ships` | client class `PROJECT` (`"match": "casefold"`), `deny` `Bluebird` | Redacted (`[PROJECT_1]`) |

### What the models catch without a list

`ORGANIZATION` is Tier B ("organization tied to a person"), found by GLiNER-PII and Qwen3-4B. Both layers have real limits on business documents:

- The LLM looks only at runs of capitalized words, so a lowercase brand name (such as `acme`) depends on the classifier alone unless you list it in `deny`.
- The LLM prompt asks for organizations tied to a person (employer, bank, clinic, pharmacy, insurer) and treats product names as `NONE`. Use `deny` and `patterns` for products, projects and companies in contracts or board packs.
- Model recall on `ORGANIZATION` has only been measured on the bundled fictitious intake form; it has not been measured on contracts, board packs or vendor emails.

### Other limits

- Each alias gets its own placeholder number (`[CLIENT_1]` for `"Acme Widgets"`, `[CLIENT_2]` for `"Acme"`), which shows the reader two distinct strings were replaced.
- All `deny` and `allow` entries live inline in the profile JSON; there is no loader for external one-name-per-line term files yet.
- Each value is judged on its own (Tier C). Even with every name removed, a combination of industry, city, revenue and headcount can still identify a company.
