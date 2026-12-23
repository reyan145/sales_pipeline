-- Fails if mart row count != stg_crm_opportunities row count.
-- Proves joins neither dropped OPP-013 nor fanned out OPP-020.
with mart as (
    select count(*) as n from {{ ref('fct_sales_pipeline_health') }}
),
opps as (
    select count(*) as n from {{ ref('stg_crm_opportunities') }}
)
select mart.n as mart_rows, opps.n as opportunity_rows
from mart
cross join opps
where mart.n != opps.n