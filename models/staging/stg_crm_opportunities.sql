select
    opportunity_id,
    opportunity_name,
    owner_id,
    cast(amount as numeric) as amount,
    created_at,
    date(created_at) as created_date,
    is_test_record
from {{ ref('src_crm_opportunities') }}