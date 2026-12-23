select
    employee_id   as owner_id,
    employee_name as owner_name,
    role          as owner_role,
    team_lead,
    is_active     as is_owner_active
from {{ ref('src_sales_people') }}