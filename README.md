# Social Post Classifier

I built this to answer a question I kept running into at work: when a marketing team tracks a hashtag, how much of what they're looking at is actually people talking about that thing?

Turns out, for some hashtags, not a lot.

The pipeline pulls public posts from Mastodon by hashtag, checks how much of each hashtag is real conversation, scores the sentiment, and then compares the mood of the raw hashtag with the mood of the posts that are actually real. It runs every night on GitHub Actions and costs me nothing apart from the database.

## Why bother

If you've ever pulled social data by hashtag you'll know the problem. Under #fitness you get gym posts, sure, but you also get news bots, people stuffing 40 hashtags onto one post to reach everyone, and stuff that has nothing to do with fitness. So when someone says "#fitness is 48% positive", that number is partly measuring junk.

I wanted two things per hashtag:

- a **quality score**: out of every 100 posts, how many are real (original, not stuffed with tags, actually on topic)
- a **gap**: how many percentage points you'd be off by if you read the mood off the raw hashtag instead of just the real posts

## What I found

This is from roughly 3,100 English posts across 12 hashtags, so treat it as a snapshot. The numbers shift a bit every time it runs.

Quality is all over the place. #sports, #movies and #gaming come out at about two-thirds real. #fitness is under a third.

| Hashtag | Posts | Quality score | Not stuffed | On topic |
|---|---|---|---|---|
| sports | 301 | 66% | 97% | 68% |
| movies | 295 | 66% | 82% | 78% |
| gaming | 273 | 66% | 98% | 68% |
| ai | 262 | 65% | 94% | 68% |
| tech | 417 | 57% | 93% | 61% |
| books | 267 | 55% | 82% | 68% |
| travel | 271 | 52% | 88% | 56% |
| food | 300 | 51% | 78% | 63% |
| fashion | 186 | 46% | 86% | 53% |
| music | 226 | 45% | 68% | 65% |
| news | 222 | 42% | 86% | 53% |
| fitness | 123 | 29% | 67% | 42% |

The part I didn't expect was the sentiment. I assumed junk would make hashtags look either happier or sadder. What it actually does is make them look *flatter*. Most of the junk is adverts and headlines with no feeling in them, so it waters everything down.

#fitness is the clearest example. Only 36 of its 123 posts passed the quality checks. Look at all 123 and 48 in every 100 are positive. Look at just the 36 real ones and it's 61 in every 100. Negative goes up too, from 15 to 25. So reading the raw hashtag, you'd think people barely care about fitness. They care a lot, the noise just drowns it out.

#fashion on the other hand barely moves (61 to 66 positive, 7.5 to 8 negative). For that one the raw hashtag is fine to use.

| | #fitness | #fashion |
|---|---|---|
| Real posts | 36 of 123 | 86 of 186 |
| Positive, raw vs real | 48.0 vs 61.1 | 60.8 vs 66.3 |
| Positive gap | **13.1** | 5.5 |
| Negative, raw vs real | 15.4 vs 25.0 | 7.5 vs 8.1 |
| Negative gap | **9.6** | 0.6 |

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

GitHub Actions runs the lot in order every night at 00:15 UTC: `dbt debug`, `ignition.py`, `dbt run`, `sentiment.py`, then `dbt build` (which also runs the tests). There's a Run workflow button too for when I want it now.

A post counts as real if it passes all three of these:

- **not a boost.** In practice this never fails, because Mastodon's hashtag feed doesn't seem to return boosts at all. Kept it in anyway.
- **8 hashtags or fewer.**
- **on topic.** Its own words (hashtags removed) have to contain at least one keyword for that hashtag. The keywords live in a seed file, about 30 per hashtag.

## Things I got wrong along the way

Honestly this section is probably the most useful part of the README.

**The first #tech score was 8%.** I nearly believed it. When I actually read the failing posts, most of them were obviously tech (Nvidia, C++, malware, benchmarks), they just didn't use any of my 10 keywords. The word "tech" wasn't even on the list. So the score was measuring my keyword list, not the hashtag. I fixed it, then realised I'd given #tech 40 keywords and everything else 10, which isn't a fair comparison. Ended up giving every hashtag about 30 general words, and deliberately didn't copy words from the failing posts because that's just tuning the measure to the sample.

**The stuffing limit started at 5.** I'd picked it out of nowhere. When I checked the median tag count per hashtag, #music's typical post had 7, so the rule was failing normal posts and basically measuring how much music people like hashtags. The highest median was 7, so I moved it to 8. Posts with 40 or 59 tags still get caught.

**My first sentiment comparison showed zero difference for every single hashtag.** Too perfect. I'd written `passed_quality_check is not null`, and true and false are both not null, so "clean" was just everything again. Then I fixed it to `is false`, which averaged the junk instead. Third time lucky.

**Average sentiment scores were useless.** 0.134 vs 0.12 means nothing to anyone. Switching to "out of every 100 posts, how many are positive" is what made the whole thing readable.

## Trade-offs I made on purpose

- **No paid services.** Fixed budget. So VADER instead of an AI model for sentiment, GitHub Actions instead of Lambda (no containers, and it runs Python and dbt in one go).
- **The database accepts connections from anywhere, protected by a strong password.** GitHub's machines change IP every run, so there's no fixed address to allow. The data is public posts with no usernames, so I was OK with that here. If this were real I'd make the database private, run the pipeline inside the VPC, and let it out to the internet through a NAT gateway. Or at minimum, have each run add its own IP to the security group and remove it at the end.
- **Sentiment label lives in SQL, not Python.** Python just stores VADER's number. If I want to change the cut-off (currently 0.05 either side, which is VADER's own default), I rerun dbt instead of rescoring thousands of posts.

## What it doesn't do well

Keyword matching is a blunt way to decide if something is on topic. Anything on topic in words I didn't think of counts as off topic. It's one server, English only, recent posts only, so it's not "Mastodon" and definitely not a brand's actual customers. VADER doesn't get sarcasm. And some hashtags have so few real posts (#fitness has 36) that a couple of posts can swing the percentages.

## Running it

You need Python 3.13 and a Postgres database with these two tables:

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

Then:

```bash
python3 -m venv venv
source venv/bin/activate
pip install -r requirements.txt
```

Put your connection details in a `.env` in the root (don't commit it):

```text
DB_HOST=...
DB_PORT=5432
DB_NAME=...
DB_USER=...
DB_PASSWORD=...
```

And run it in this order:

```bash
set -a; source .env; set +a
python ignition.py
cd transform && dbt seed --profiles-dir . && dbt run --profiles-dir . && cd ..
python sentiment.py
cd transform && dbt build --profiles-dir .
```

The result ends up in `dbt_dev.fct_quality_score_tbl`. Every column is described in `transform/models/fact/schema.yml` if you want the exact calculations.

To run it on GitHub instead, add the five `DB_` values as repository secrets and the workflow in `.github/workflows/pipeline.yml` takes care of the rest.
