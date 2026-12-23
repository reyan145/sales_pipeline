select
    task_id,
    nullif(trim(opportunity_id), '') as opportunity_id,
    trim(task_status) as task_status,
    created_at,
    due_date,
    completed_at
from {{ ref('src_crm_tasks') }}