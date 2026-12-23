-- Grain: one row per opportunity_id
-- Purpose: roll up all tasks per opportunity into counts + latest activity timestamps

select
    opportunity_id,

    -- task counts
    countif(task_status != 'Completed') as open_task_count,
    countif(task_status != 'Completed'
            and due_date is not null
            and due_date < date('{{ var("reporting_date") }}')) as overdue_task_count,
    countif(task_status = 'Completed'
            and completed_at is not null) as completed_task_count,

    -- latest timestamps
    max(case when task_status = 'Completed' then completed_at end) as latest_completed_at,
    max(created_at) as latest_created_at,

    -- latest task activity (fallback rule: completed_at if any completed, else created_at)
    case
        when countif(task_status = 'Completed' and completed_at is not null) > 0
            then max(case when task_status = 'Completed' then completed_at end)
        else max(created_at)
    end as latest_task_activity_at

from {{ ref('stg_crm_tasks') }}
where opportunity_id is not null
group by opportunity_id