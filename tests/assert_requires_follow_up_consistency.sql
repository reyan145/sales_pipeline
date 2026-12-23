-- Fails if requires_follow_up disagrees with its definition.
select opportunity_id
from {{ ref('fct_sales_pipeline_health') }}
where requires_follow_up
      != (
          is_eligible_active
          and (
              is_stale
              or overdue_task_count > 0
              or not has_recent_follow_up
          )
      )