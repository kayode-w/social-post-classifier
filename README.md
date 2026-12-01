# Social Post Classifier

I built this to answer a question I kept running into at work, when a marketing team tracks a hashtag, how much of what they're looking at is actually people talking about that thing?

Turns out, for some hashtags, not a lot.

The pipeline pulls public posts from Mastodon by hashtag, checks how much of each hashtag is real conversation, scores the sentiment, and then compares the mood of the raw hashtag with the mood of the posts that are actually real. It runs every night on GitHub Actions and costs me nothing apart from the database.

## Why bother

If you've ever pulled social data by hashtag you'll know the problem. Under #fitness you get gym posts, sure, but you also get news bots, people stuffing 40 hashtags onto one post to reach everyone, and stuff that has nothing to do with fitness. So when someone says "#fitness is 48% positive", that number is partly measuring junk.

So for each hashtag I wanted a **quality score**, meaning out of every 100 posts how many are real (original, not stuffed with tags, actually on topic), and a **gap**, meaning how many percentage points you'd be off by if you read the mood off the raw hashtag instead of just the real posts.

## What I found

This is from roughly 3,100 English posts across 12 hashtags, so treat it as a snapshot. The numbers shift a bit every time it runs.

Quality is all over the place. #sports, #movies and #gaming come out at about two-thirds real, #fitness is under a third.

The part I didn't expect was the sentiment. I assumed junk would make hashtags look either happier or sadder. What it actually does is make them look *flatter*. Most of the junk is adverts and headlines with no feeling in them, so it waters everything down.

Here's how the report gets built, using two real hashtags, #fitness where the noise matters a lot and #fashion where it barely does. Each number is built from the ones before it, so you can follow it top to bottom.

**Step 1, the counts.** Everything starts as a simple count of posts per hashtag.

| # | Metric | In plain words | SQL | #fitness | #fashion |
|---|---|---|---|---|---|
| 1 | `posts` | All posts under the hashtag, junk included | `count(*)` | 123 | 186 |
| 2 | `passed_qc` | Posts that passed all three quality checks, the real ones | `sum(case when passed_quality_check then 1 else 0 end)` | 36 | 86 |
| 3 | `positive_all` | Positive posts, out of all of them | `sum(case when sentiment_label = 'positive' then 1 else 0 end)` | 59 | 113 |
| 4 | `positive_clean` | Positive posts that are **also** real | `sum(case when passed_quality_check and sentiment_label = 'positive' then 1 else 0 end)` | 22 | 57 |
| 5 | `negative_all` | Negative posts, out of all of them | `sum(case when sentiment_label = 'negative' then 1 else 0 end)` | 19 | 14 |
| 6 | `negative_clean` | Negative posts that are **also** real | `sum(case when passed_quality_check and sentiment_label = 'negative' then 1 else 0 end)` | 9 | 7 |

**Step 2, turn the counts into "out of every 100".**

| # | Metric | In plain words | Calculation | #fitness | #fashion |
|---|---|---|---|---|---|
| 7 | `quality_score` | Out of every 100 posts, how many are real conversation | 2 ÷ 1 × 100 | 29.3 | 46.2 |
| 8 | `pct_positive_all` | The positive share you'd report if you just read the raw hashtag | 3 ÷ 1 × 100 | 48.0 | 60.8 |
| 9 | `pct_positive_clean` | The positive share if you only look at the real posts | 4 ÷ 2 × 100 | 61.1 | 66.3 |
| 10 | `pct_negative_all` | The negative share from the raw hashtag | 5 ÷ 1 × 100 | 15.4 | 7.5 |
| 11 | `pct_negative_clean` | The negative share from the real posts only | 6 ÷ 2 × 100 | 25.0 | 8.1 |

Notice the "clean" ones divide by the real posts (row 2), not all of them, and only count positives or negatives that are themselves real. If you only swap the bottom number you get 19 ÷ 36 = 52.8% negative for #fitness, which describes nobody.

**Step 3, the gap.** This is the bit that actually matters to a marketer.

| # | Metric | In plain words | Calculation | #fitness | #fashion |
|---|---|---|---|---|---|
| 12 | `positive_gap` | If I read positivity off the raw hashtag, how many points off I'd be from the real conversation | 9 − 8 | **13.1** | 5.5 |
| 13 | `negative_gap` | Same thing for negativity | 11 − 10 | **9.6** | 0.6 |

So on #fitness, the raw hashtag says 48 in every 100 posts are positive, the real posts say 61. That's 13 positive posts in every 100 that the junk is hiding. Same story for negative, 15 vs 25. Reading the raw hashtag you'd think people barely care about fitness. They care a lot, the noise just drowns it out.

On #fashion the gaps are small (5.5 and 0.6), so for that one the raw hashtag is close enough to use as it is.

The report also has `pct_original`, `pct_not_stuffed` and `pct_on_topic`, which work the same way as `quality_score` but for each check on its own, so you can see *why* a hashtag scores low. #fitness, for example, is mostly let down by topic, only 42 in every 100 posts actually talk about fitness.

## How it's put together

```text
Mastodon API
   │  dealer.py   fetch posts per hashtag (follows the pagination links, 3 pages max)
   │  loader.py   insert into Postgres, skip anything already there
   ▼  (ignition.py runs both)
raw_posts on AWS RDS
   │  dbt: stg_posts  (strip the HTML, pull the hashtags out of the text, count tags)
   │  sentiment.py    (VADER scores anything that hasn't been scored yet)
   ▼
post_sentiment
   │  dbt: stg_post_sentiment  (adds positive / neutral / negative)
   │  dbt: fct_post_quality    (the three checks, one row per post)
   ▼
fct_quality_score_tbl  (one row per hashtag, the table above)
```

GitHub Actions runs the lot in order every night at 00:15 UTC, starting with `dbt debug`, then `ignition.py`, `dbt run`, `sentiment.py`, and finally `dbt build`, which also runs the tests. There's a Run workflow button too for when I want it now.

A post counts as real if it passes all three of these.

- **Not a boost.** In practice this never fails, because Mastodon's hashtag feed doesn't seem to return boosts at all. Kept it in anyway.
- **8 hashtags or fewer.**
- **On topic.** Its own words (hashtags removed) have to contain at least one keyword for that hashtag. The keywords live in a seed file, about 30 per hashtag.

## Things I got wrong along the way

Honestly this section is probably the most useful part of the README.

**The first #tech score was 8%.** I nearly believed it. When I actually read the failing posts, most of them were obviously tech (Nvidia, C++, malware, benchmarks), they just didn't use any of my 10 keywords. The word "tech" wasn't even on the list. So the score was measuring my keyword list, not the hashtag. I fixed it, then realised I'd given #tech 40 keywords and everything else 10, which isn't a fair comparison. Ended up giving every hashtag about 30 general words, and deliberately didn't copy words from the failing posts because that's just tuning the measure to the sample.

**The stuffing limit started at 5.** I'd picked it out of nowhere. When I checked the median tag count per hashtag, #music's typical post had 7, so the rule was failing normal posts and basically measuring how much music people like hashtags. The highest median was 7, so I moved it to 8. Posts with 40 or 59 tags still get caught.

**My first sentiment comparison showed zero difference for every single hashtag.** Too perfect. I'd written `passed_quality_check is not null`, and true and false are both not null, so "clean" was just everything again. Then I fixed it to `is false`, which averaged the junk instead. Third time lucky.

**Average sentiment scores were useless.** 0.134 vs 0.12 means nothing to anyone. Switching to "out of every 100 posts, how many are positive" is what made the whole thing readable.

## Trade-offs I made on purpose

- **No paid services.** Fixed budget, so VADER instead of an AI model for sentiment, and GitHub Actions instead of Lambda (no containers, and it runs Python and dbt in one go).
- **The database accepts connections from anywhere, protected by a strong password.** GitHub's machines change IP every run, so there's no fixed address to allow. The data is public posts with no usernames, so I was OK with that here. If this were real I'd make the database private, run the pipeline inside the VPC, and let it out to the internet through a NAT gateway. Or at minimum, have each run add its own IP to the security group and remove it at the end.
- **Sentiment label lives in SQL, not Python.** Python just stores VADER's number. If I want to change the cut-off (currently 0.05 either side, which is VADER's own default), I rerun dbt instead of rescoring thousands of posts.

## What it doesn't do well

Keyword matching is a blunt way to decide if something is on topic. Anything on topic in words I didn't think of counts as off topic. It's one server, English only, recent posts only, so it's not "Mastodon" and definitely not a brand's actual customers. VADER doesn't get sarcasm. And some hashtags have so few real posts (#fitness has 36) that a couple of posts can swing the percentages.

## Running it

You need Python 3.13 and a Postgres database with these two tables.

```sql
create table public.raw_posts (
    post_id        varchar primary key,
    content_html   text,
    created_at     timestamptz,
    language       varchar,
    instance       varchar,
    is_reblog      boolean,
    source_hashtag varchar,
    tags           varchar[],
    author_server  varchar,
    loaded_at      timestamptz
);

create table public.post_sentiment (
    post_id   varchar primary key,
    compound  numeric,
    scored_at timestamptz
);
```

Set up the environment.

```bash
python3 -m venv venv
source venv/bin/activate
pip install -r requirements.txt
```

Put your connection details in a `.env` in the root (don't commit it).

```text
DB_HOST=...
DB_PORT=5432
DB_NAME=...
DB_USER=...
DB_PASSWORD=...
```

And run it in this order.

```bash
set -a; source .env; set +a
python ignition.py
cd transform && dbt seed --profiles-dir . && dbt run --profiles-dir . && cd ..
python sentiment.py
cd transform && dbt build --profiles-dir .
```

The result ends up in `dbt_dev.fct_quality_score_tbl`. Every column is described in `transform/models/fact/schema.yml` if you want the exact calculations.

To run it on GitHub instead, add the five `DB_` values as repository secrets and the workflow in `.github/workflows/pipeline.yml` takes care of the rest.
