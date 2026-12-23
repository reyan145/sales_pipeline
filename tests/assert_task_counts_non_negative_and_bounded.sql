-- Fails if counts are negative or overdue exceeds open.
select opportunity_id
from {{ ref('fct_sales_pipeline_health') }}
where open_task_count < 0
   or overdue_task_count < 0
   or overdue_task_count > open_task_count