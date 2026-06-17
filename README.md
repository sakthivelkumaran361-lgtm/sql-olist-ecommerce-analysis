# SQL Analysis: Brazilian E-Commerce (Olist Dataset)

**Author:** Kumaragurubaran Sakthivel
**Tools:** MySQL 8.4, MySQL Workbench, Git/GitHub
**Status:** Personal project, built as part of a structured 21-day SQL self-study plan



## TL;DR

18 SQL queries against a real 6-table, ~100k-order e-commerce dataset — from
basic filtering up through multi-CTE window function pipelines. Hit and fixed
real bugs along the way (accidental cross join that exhausted disk space,
a NULL-vs-empty-string data trap, SUM vs AVG giving a plausible-but-wrong
answer). Flagship finding: orders that miss their carrier shipping deadline
are ~5x more likely to arrive late to the customer — a genuinely actionable
insight, with an honest correlation-vs-causation caveat attached.

**Only sweat reading if you'd care, I think you would?**
**Full breakdown, methodology, and the data-quality fights below** ↓ 

## Contents

- [A note on AI usage](#a-note-on-ai-usage)
- [Why this dataset](#why-this-dataset)
- [Tech stack](#tech-stack)
- [The schema](#the-schema-how-the-6-tables-actually-connect)
- [How the data got loaded](#how-the-data-got-loaded-and-the-three-separate-ways-it-fought-back)
- [Data discrepancies I noticed](#data-discrepancies-i-noticed-and-what-i-did-about-them)
- [Tables ignored, and why](#tables-ignored-and-why)
- [The 18 questions](#the-18-questions)
- [The flagship question](#the-flagship-question-does-a-late-carrier-handoff-predict-a-late-delivery)
- [Overall takeaway](#overall-takeaway)
- [Reflection](#reflection)


## A note on AI usage

This project was built with Claude (Anthropic) as a learning and debugging aid
throughout a structured 21-day SQL self-study plan. Specifically, Claude was
used to:

- Frame and phrase business questions in a way that mapped clearly to SQL
  concepts (e.g. translating "which sub-categories are above average" into a
  two-step CTE problem)
- Diagnose bugs when a query failed or returned incorrect results — including
  catching a missing JOIN condition that triggered an accidental cross join,
  a NULL-vs-empty-string data quality issue, and a WHERE-vs-HAVING placement
  error
- Explain *why* a fix worked, not just what to change, so the underlying
  concept could be applied to the next query independently

Every query in this repository was written by hand. AI was not used to
generate SQL — it was used the way a mentor or senior colleague would be: to
ask clarifying questions, explain unfamiliar error messages, and point out
what to investigate when something looked wrong. All design decisions (which
tables to join, which aggregation level to use, how to interpret results)
were made independently.

---

## What this actually is

I took a real, messy, multi-table e-commerce dataset and asked it 18 business
questions of increasing difficulty — from "how many orders do we have" all the
way up to "does shipping the package late to the carrier actually increase the
risk of it arriving late to the customer" (spoiler: yes, by about 5x).

This isn't a Titanic dataset. It isn't Superstore either, much as I have
genuine affection for the dashboard that taught me my first JOIN. This is a
real relational schema with 6 tables, ~99,000 orders, and enough data quality
problems to make me question my life choices for about 45 minutes on a Tuesday.
More on that below.

---

## Why this dataset

I deliberately avoided the two most overused "beginner portfolio" datasets
(you know the ones). I wanted something that:

- Forces genuine multi-table JOINs, not 2-table toy examples
- Has real-world messiness — missing values, inconsistent formats, the works
- Lets me ask questions a logistics/e-commerce business would actually care about
- Isn't something every other junior analyst's GitHub already has a copy of

Olist ticked every box. It's a real (anonymised) Brazilian marketplace dataset
covering ~100,000 orders across customers, sellers, products, payments, and
logistics — basically a smaller, public version of what an actual data team
would be staring at on a Monday morning.

**Source:** [Olist Brazilian E-Commerce Public Dataset](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) (Kaggle, public domain)

---

## Tech stack

- **MySQL 8.4** via MySQL Workbench — all 18 queries written and tested here
- **SQL concepts used:** filtering, multi-table JOINs (up to 4 tables), CASE WHEN,
  conditional aggregation, CTEs (single, stacked, and cross-joined), subqueries,
  window functions (RANK, PARTITION BY, LAG)
- **Git/GitHub** for version control and hosting — also my first time using either,
  so if the commit history looks like someone learning to drive, that's because it is

---

## The schema (how the 6 tables actually connect)
customers ──(customer_id)──> orders ──(order_id)──> order_items ──(product_id)──> products

│                         │

(order_id)                (seller_id)

│                         │

payments                  sellers

Two grain-level things worth knowing if you're reading the queries:
- `orders` is one row per order. `order_items` is one row per **item within**
  an order — an order with 3 products generates 3 rows. JOINing these two
  carelessly is how you accidentally triple-count revenue. (I learned this
  by accidentally tripling some revenue. We'll get to that.)
- `payments` can have multiple rows per order too (split payments, multiple
  instalment records). Same trap, different table.

---

## How the data got loaded (and the three separate ways it fought back)

I originally tried MySQL Workbench's Table Data Import Wizard. For a 9-file,
~700MB dataset, this was roughly as fast as reading each row aloud. I switched
to `LOAD DATA INFILE` for bulk loading instead, which is MySQL's native fast
loader — and then spent the next hour finding out exactly how many ways a
real-world CSV can break a "simple" bulk load.

**Problem 1 — `secure_file_priv` blocking the load entirely.**
MySQL only allows `LOAD DATA INFILE` to read from one specific, server-approved
folder. Found it with `SHOW VARIABLES LIKE 'secure_file_priv';`, moved the CSVs
there, fixed.

**Problem 2 — the `reviews` table point-blank refused to load.**
The review text column contains free-form customer comments in Portuguese,
including actual line breaks *inside* quoted fields. MySQL's line-by-line
reader interpreted those embedded newlines as new rows, which corrupted the
column alignment from roughly row 77,917 onward. I tried widening columns,
switching line terminators, and eventually just tried the GUI import wizard
out of spite. It imported 228 rows out of ~99,224 and gave up.

**Decision: dropped the `reviews` table entirely.** Review sentiment would
have been a nice-to-have for this analysis, not a need-to-have, and I'd
rather ship 6 clean, trustworthy tables than 7 tables where one of them is
quietly lying to me. (See "Tables ignored" below for the full reasoning.)

**Problem 3 — `products` table threw 1,838 warnings on load.**
Several rows had genuinely blank values for `product_name_length`,
`product_description_length`, and `product_photos_qty` — not malformed data,
just real gaps in the source. Used `LOAD DATA INFILE ... IGNORE ...` so MySQL
converted the blanks to NULL instead of rejecting the rows outright. All
32,951 rows loaded; the gaps are now honestly represented as NULL rather than
silently dropped or wrongly defaulted to zero.

---

## Data discrepancies I noticed (and what I did about them)

**1. `product_category_name` had both NULL values AND empty strings (`''`).**
These are not the same thing in SQL, and I found that out the hard way when
my `WHERE category IS NOT NULL` filter let a blank-category group sneak
straight into my Q15 results, ranked #1, looking suspiciously like a real
category. Fixed by filtering both: `WHERE category IS NOT NULL AND category != ''`.
Worth knowing if you're ever handed a CSV-sourced table — "missing" data
shows up in more than one disguise.

**2. Date columns are stored as text, not as actual DATE types.**
Olist's CSV exports timestamps as `YYYY-MM-DD HH:MM:SS` strings. I kept them
as VARCHAR on load (deliberately — converting them at import time risked
silently dropping malformed rows) and `CAST(... AS DATE)` them inline whenever
a query actually needed date comparison or ordering. Slightly more typing per
query, zero risk of losing data on import.

**3. Some orders have no delivery date at all** (cancelled, or simply never
delivered). Every CASE WHEN comparing delivery dates includes an explicit
`ELSE 'Unknown'`/`'Not Delivered'` branch, so those orders get a clear label
instead of silently vanishing or breaking the count.

---

## Tables ignored, and why

| Table | Verdict | Reason |
|---|---|---|
| `reviews` | **Dropped** | Malformed multi-line text fields broke every load attempt; 228/99,224 rows loaded via GUI wizard wasn't worth building the analysis on |
| `geolocation` | **Not used** | Maps zip codes to lat/long — useful for actual mapping/geospatial work, not needed for any of the 18 business questions asked here |
| `product_category_name_translation` | **Not used** | Maps Portuguese category names to English. Didn't translate for this version — category names appear in Portuguese throughout. (Honestly, mostly because by the time I got there I'd had enough of CSVs for one weekend.) |

---

## The 18 questions

Full queries with inline comments and methodology notes live in
[`queries.sql`](./queries.sql). Difficulty roughly increases as you go down
the list — Q1–4 are warm-ups, Q12–18 are where the CTEs and window functions
show up and things get properly interesting.

A few of the actual results, because numbers without context are boring:

**Top product categories by items sold (Q2):**
`cama_mesa_banho` (bed/bath/table) leads with 11,115 items sold, followed by
`beleza_saude` (health/beauty) at 9,670 and `esporte_lazer` (sports/leisure)
at 8,641.

**Customer distribution by state (Q4):**
São Paulo (SP) dominates with 41,746 customers — more than 3x the next state
(Rio de Janeiro, 12,852). Brazil's e-commerce demand is heavily concentrated
in its most populous state, which is either a fascinating insight or
completely obvious depending on how much you already knew about Brazilian
demographics going in.

**Top sellers by revenue (Q6):**
Top seller generated R$229,472.63 in total revenue — and 7 of the top 10
sellers are based in São Paulo state, reinforcing the SP concentration pattern
seen on the customer side too.

**Payment method breakdown (Q8):**
Credit card dominates with 76,795 uses (avg payment value R$163.32), followed
by boleto (a Brazilian payment slip method) at 19,784 uses. Notably, boleto's
average payment value (R$145.03) is close to credit card's — so it's not a
"small purchases only" payment method, despite requiring more manual effort
than tapping a card.

---

## The flagship question: does a late carrier handoff predict a late delivery?

This is the one I'm actually proud of, so it gets its own section.

**The question:** every seller has a `shipping_limit_date` — the deadline to
hand the package to the carrier. I wanted to know: if a seller misses that
deadline, does the package actually arrive late to the customer too? Or does
Olist's logistics network just absorb the delay and nobody downstream notices?

**Why this question specifically:** every other question in this project
answers "what happened." This one asks "does X predict Y" — which needed me
to build two independent classification layers (handoff timing, delivery
timing), combine them, and then express the result as a percentage *within
each handoff group* rather than as raw counts — because raw counts alone
would have hidden the actual relationship. (My first attempt at this query
genuinely told me "no correlation found," because I was eyeballing absolute
counts instead of the rate within each group. I was wrong. Reading your own
results correctly turns out to be a skill too.)

**The result:**

| Handoff Status | % Delivered Late |
|---|---|
| Late Handoff | **25.52%** |
| On-time Handoff | **5.25%** |

A late carrier handoff makes a late delivery roughly **5x more likely.**

**The honest caveat:** this is a strong correlation, not proven causation.
It's plausible something else entirely — specific underperforming sellers,
or weaker logistics infrastructure in certain regions — is driving both the
late handoff *and* the late delivery independently. I'm flagging this not to
hedge nervously, but because pretending correlation is causation is exactly
the kind of overclaim that gets a junior analyst's finding picked apart in
a stakeholder meeting.

**The actionable bit anyway:** even without proven causation, the relationship
is strong enough to be operationally useful. Flagging orders approaching their
`shipping_limit_date` for proactive seller follow-up is a clear, low-effort
lever with a plausible payoff — which is really all a business needs from an
analysis like this to act on it.

Full query (4 CTEs deep) is Q18 in `queries.sql`.

---

## Overall takeaway

Most of Olist's commercial activity is geographically concentrated in São
Paulo — customers, sellers, and revenue all skew heavily toward it. Delivery
performance is generally strong (most orders arrive early relative to
estimate), but carrier handoff timing is a genuine, measurable early-warning
signal for delivery risk, and one that's operationally actionable today
rather than requiring new data collection.

---

## Reflection

**What went well:**
I can now write a 4-table JOIN without flinching, build a multi-CTE pipeline
to answer a genuinely open-ended question, and — more importantly — read a
result and ask "wait, does this number actually mean what I think it means"
before declaring victory. The flagship question is proof of that last point;
my first read of the data was wrong, and I caught it.

**What went wrong (repeatedly, and educationally):**
- Forgot an `ON` clause once and accidentally tried to cross-join two tables
  into 3.7 billion rows. MySQL did not appreciate this.
- Mixed up WHERE and HAVING more times than I'd like to admit publicly in a
  README, but here we are, being honest.
- Confused `SUM()` with `AVG()` in a way that produced a perfectly plausible,
  perfectly wrong answer — the most dangerous kind of bug, because nothing
  about it looks broken.
- Ran out of disk space mid-project because of the cross-join above. Genuinely
  did not know that was a way to run out of disk space until it happened to me.

**Advantages of working this way:**
Using a real multi-table schema instead of a flattened spreadsheet meant every
JOIN-related mistake I could possibly make, I made — and fixed — before ever
sitting in an actual interview. I'd rather discover "I forgot an ON clause"
here than live, on a call, with someone watching my screen.

**Disadvantages:**
It is slower. Significantly slower than working with a single pre-flattened
table. A simpler dataset would have let me "finish" faster. I don't think
faster would have meant better, but I'll admit it would have meant less
swearing at MySQL Workbench's import wizard.

**What I'm focusing on next:**
Date/time functions in proper depth (I leaned on `CAST(... AS DATE)` as a
workaround throughout this project rather than learning the full date toolkit
properly), tightening up the JOIN-discipline habits above until they're fully
automatic rather than "automatic unless I'm tired," and then moving into
Power BI to turn some of these findings into an actual dashboard instead of
a results grid in Workbench.

---

## Repository structure
sql-olist-project/

├── README.md          ← you are here

└── queries.sql         ← all 18 queries, fully commented, with methodology notes


---

## Contact

Kumaragurubaran Sakthivel
[[LinkedIn](https://www.linkedin.com/in/kumaragurubaran-sakthivel/)] · [sakthivelkumaran361@gmail.com] · UK Graduate Visa valid until February 2028 — no sponsorship required




