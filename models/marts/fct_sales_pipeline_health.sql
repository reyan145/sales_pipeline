-- models/marts/fct_sales_pipeline_health.sql
-- Grain: one row per opportunity_id

with opportunities as (

    select * from {{ ref('stg_crm_opportunities') }}

),

final as (

    select
        -- opportunity basics
        o.opportunity_id,
        o.opportunity_name,
        o.owner_id,
        o.amount,
        o.created_at,
        o.created_date,
        o.is_test_record,

        -- owner info (from sales people)
        sp.owner_name,
        sp.owner_role,
        sp.is_owner_active,
        sp.team_lead,

        -- latest stage (from intermediate stage model)
        ls.latest_stage,
        coalesce(ls.pipeline_category, 'unknown')           as pipeline_category,
        ls.latest_stage_changed_at,
        date_diff(
            date('{{ var("reporting_date") }}'),
            date(ls.latest_stage_changed_at),
            day
        )                                                   as days_in_current_stage,

        -- task summary (from intermediate task model)
        coalesce(ts.open_task_count, 0)                     as open_task_count,
        coalesce(ts.overdue_task_count, 0)                  as overdue_task_count,
        ts.latest_task_activity_at,
        date_diff(
            date('{{ var("reporting_date") }}'),
            date(ts.latest_task_activity_at),
            day
        )                                                   as days_since_last_task_activity,

        -- flags
        (
            not o.is_test_record
            and coalesce(sp.is_owner_active, false)
            and coalesce(sp.owner_role, '') in ('Sales Representative', 'Sales Manager')
            and coalesce(ls.pipeline_category, 'unknown') = 'active'
        )                                                   as is_eligible_active,

        (
            not o.is_test_record
            and coalesce(sp.is_owner_active, false)
            and coalesce(sp.owner_role, '') in ('Sales Representative', 'Sales Manager')
            and coalesce(ls.pipeline_category, 'unknown') = 'active'
            and date_diff(
                    date('{{ var("reporting_date") }}'),
                    date(ls.latest_stage_changed_at),
                    day
                ) > 14
        )                                                   as is_stale,

        (
            ts.latest_task_activity_at is not null
            and date_diff(
                    date('{{ var("reporting_date") }}'),
                    date(ts.latest_task_activity_at),
                    day
                ) <= 14
        )                                                   as has_recent_follow_up,

        -- requires follow-up (uses the flags above)
        (
            not o.is_test_record
            and coalesce(sp.is_owner_active, false)
            and coalesce(sp.owner_role, '') in ('Sales Representative', 'Sales Manager')
            and coalesce(ls.pipeline_category, 'unknown') = 'active'
            and (
                date_diff(
                    date('{{ var("reporting_date") }}'),
                    date(ls.latest_stage_changed_at),
                    day
                ) > 14
                or coalesce(ts.overdue_task_count, 0) > 0
                or not (
                    ts.latest_task_activity_at is not null
                    and date_diff(
                            date('{{ var("reporting_date") }}'),
                            date(ts.latest_task_activity_at),
                            day
                        ) <= 14
                )
            )
        )                                                   as requires_follow_up,

        -- follow-up reason (for the dashboard queue)
        array_to_string(array(
            select reason from unnest([
                if(
                    date_diff(
                        date('{{ var("reporting_date") }}'),
                        date(ls.latest_stage_changed_at),
                        day
                    ) > 14,
                    'Stale stage (>14d)',
                    null
                ),
                if(coalesce(ts.overdue_task_count, 0) > 0, 'Overdue task(s)', null),
                if(
                    ts.latest_task_activity_at is null
                    or date_diff(
                            date('{{ var("reporting_date") }}'),
                            date(ts.latest_task_activity_at),
                            day
                        ) > 14,
                    'No recent follow-up',
                    null
                )
            ]) as reason
            where reason is not null
        ), '; ')                                            as follow_up_reason

    from opportunities o
    left join {{ ref('stg_sales_people') }} sp
        on o.owner_id = sp.owner_id
    left join {{ ref('int_opportunity_latest_stage') }} ls
        on o.opportunity_id = ls.opportunity_id
    left join {{ ref('int_opportunity_task_summary') }} ts
        on o.opportunity_id = ts.opportunity_id

)

select * from final