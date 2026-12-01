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
*
from prime