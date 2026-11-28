with prime as
(
    select 
        post_id,
        compound as sentiment_score,
        case
            when compound >= 0.05 then 'positive'
            when compound <= -0.05 then 'negative'
            else 'neutral'
        end as sentiment_label,
        scored_at
    from
        {{source('mastodon', 'post_sentiment')}}
)
select 
post_id,
source_hashtag,
created_at,
language,
is_original,
is_not_stuffed,
is_on_topic,
passed_quality_check,
sentiment_score,
sentiment_label,
scored_at
from prime