select
    stage_event_id,
    opportunity_id,
    trim(stage_name) as stage_name,
    changed_at
from {{ ref('src_opportunity_stage_history') }}