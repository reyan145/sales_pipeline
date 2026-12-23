-- Grain: one row per opportunity_id
-- Purpose: each opportunity's latest stage-change event, with derived pipeline_category

select
    opportunity_id,
    stage_name as latest_stage,
    case
        when stage_name in ('New', 'Qualified', 'Proposal', 'Negotiation') then 'active'
        when stage_name = 'On Hold' then 'on_hold'
        when stage_name = 'Closed Won' then 'won'
        when stage_name = 'Closed Lost' then 'lost'
        else 'unknown'
    end as pipeline_category,
    changed_at as latest_stage_changed_at
from {{ ref('stg_opportunity_stage_history') }}
qualify row_number() over (
    partition by opportunity_id
    order by changed_at desc, stage_event_id desc
) = 1