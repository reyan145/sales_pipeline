-- Fails if any stale opportunity is not eligible or has days_in_current_stage <= 14.
select opportunity_id
from {{ ref('fct_sales_pipeline_health') }}
where is_stale
  and (
      not is_eligible_active
      or coalesce(days_in_current_stage, 0) <= 14
  )