# Sales Pipeline Follow-up Dashboard — dbt Project & Summary

## Overview
This dbt project (`dbt 1.12.8`, `dbt-bigquery 1.12.5`, target dataset `sales_pipeline_dev`) builds a governed dataset, semantic metrics, lineage exposure, and validation suite for the **Sales Pipeline Follow-up Dashboard**.

- **Dashboard (Looker Studio):** https://datastudio.google.com/reporting/6c615d38-1890-4fec-a047-7d7b34e745b2

---

## 1. Model Design & Final Grain

The project follows a three-layer architecture designed to isolate raw cleanup, enforce 1:1 grain before joining, and preserve full auditability in the final mart:

- **Seeds (`seeds/`, 4 CSVs, 102 raw rows):**
  - `src_crm_opportunities` (20 rows)
  - `src_sales_people` (13 rows)
  - `src_opportunity_stage_history` (41 rows)
  - `src_crm_tasks` (28 rows)
- **Staging (`models/staging/`, materialized as `view`):**
  - `stg_crm_opportunities`: Casts `amount` to `NUMERIC` and extracts `created_date`.
  - `stg_sales_people`: Standardizes employee fields to `owner_id`, `owner_name`, `owner_role`, `team_lead`, and `is_owner_active`.
  - `stg_opportunity_stage_history`: Trims `stage_name`.
  - `stg_crm_tasks`: Normalizes blank `opportunity_id` values to `NULL` via `nullif(trim(opportunity_id), '')` and trims `task_status`.
- **Intermediate (`models/intermediate/`, materialized as `view`):**
  - `int_opportunity_latest_stage`: Collapses stage history to **1 row per `opportunity_id`** using `qualify row_number() over (partition by opportunity_id order by changed_at desc, stage_event_id desc) = 1` and derives `pipeline_category` (`active`, `on_hold`, `won`, `lost`, `unknown`).
  - `int_opportunity_task_summary`: Filters out orphan tasks (`where opportunity_id is not null`), aggregates `open_task_count`, `overdue_task_count`, and `completed_task_count` to **1 row per `opportunity_id`**, and computes `latest_task_activity_at` (latest `completed_at` if any completed tasks exist, else latest `created_at`).
- **Mart (`models/marts/`, materialized as `table`):**
  - **`fct_sales_pipeline_health`** (**Final grain: 1 row per `opportunity_id`, 20 rows**): Joins `stg_crm_opportunities` via `LEFT JOIN` to `stg_sales_people`, `int_opportunity_latest_stage`, and `int_opportunity_task_summary`. Computes `days_in_current_stage`, `days_since_last_task_activity`, `is_eligible_active`, `is_stale`, `has_recent_follow_up`, `requires_follow_up`, and a semicolon-delimited `follow_up_reason`.
  - **`metricflow_time_spine`**: Daily calendar spine (`2025-01-01` to `2027-12-31`) required by dbt 1.12 Semantic Layer validation.
- **Semantic Layer & Exposure (`models/marts/`):**
  - `_semantic_models.yml`: Defines semantic model `sales_pipeline_health` (primary entity `opportunity`, default time dimension `created_date`, 10 categorical/time dimensions, 4 measures) and 5 documented metrics:
    1. `eligible_active_pipeline_amount` — **\$1,070,000** (10 opportunities)
    2. `stale_pipeline_amount` — **\$849,000**
    3. `stale_opportunity_count` — **7**
    4. `stale_pipeline_rate` — **79.3%**
    5. `pipeline_requiring_follow_up_amount` — **\$849,000** (selected 5th task-related metric)
  - `_exposures.yml`: Documents `sales_pipeline_follow_up_dashboard` depending on `fct_sales_pipeline_health` and all 5 metrics.

---

## 2. Notable Assumptions & Edge Cases Handled

- **Deterministic snapshot date (`reporting_date = '2026-08-21'`):** Configured as a project variable in `dbt_project.yml` right after the latest observed CRM activity (`2026-08-20`), ensuring `days_in_current_stage`, `overdue_task_count`, and `has_recent_follow_up` are reproducible across runs.
- **Full opportunity retention in the mart:** All 20 opportunities (including test, closed, on-hold, unmapped-stage, and invalid-owner rows) remain in `fct_sales_pipeline_health` with explicit boolean flags rather than being pre-filtered out, so exclusions are auditable alongside eligible active pipeline.
- **Same-timestamp stage tie (`OPP-020`):** Two stage events (`1040` `Proposal` and `1041` `Negotiation`) share `changed_at = '2026-08-04 09:30:00'`; resolved deterministically by ordering by `changed_at desc, stage_event_id desc` (selecting `Negotiation`).
- **Orphan tasks (`T025`, `T026`):** Blank `opportunity_id` values are coerced to `NULL` in staging and excluded in `int_opportunity_task_summary` so they do not create a synthetic `NULL` group.
- **Orphan owner (`OPP-013`, `owner_id = 'E404'`):** Preserved via `LEFT JOIN` with `coalesce(sp.is_owner_active, false)`, keeping the mart row intact while marking `is_eligible_active = false`.
- **Unmapped stage (`OPP-019`, `Discovery`):** Mapped cleanly to `pipeline_category = 'unknown'`.
- **Missing amount (`OPP-010`, Consolidated Messenger):** Eligible and stale (`18` days in `Qualified`), so it is included in `stale_opportunity_count` (`7`) while contributing `NULL`/`0` to dollar sums.

---

## 3. Validation Performed

All validation commands were executed inside `sales_pipeline/` against BigQuery (`sales_pipeline_dev`):

| Command | Result | Details |
| --- | --- | --- |
| `dbt parse` | **Passed** (exit `0`) | Validated project, 1 semantic model, 5 metrics, 1 exposure, and generated `target/semantic_manifest.json` |
| `dbt build` | **Passed** (`PASS=51`, `WARN=0`, `ERROR=0`, `NO-OP=1`, `TOTAL=52`) | Built 4 seeds, 2 table models, 6 view models; passed all **39 data tests** (35 schema tests + 4 singular business-logic tests); 1 exposure (`NO-OP`) |
| `dbt docs generate` | **Passed** (exit `0`) | Generated `target/manifest.json` and `target/catalog.json` with full column docs and lineage |

**Singular tests (`tests/`):**
- `assert_mart_row_count_matches_opportunities`: Verifies 1:1 row-count parity between `fct_sales_pipeline_health` and `stg_crm_opportunities`.
- `assert_stale_implies_eligible_and_over_14d`: Verifies `is_stale` only triggers when `is_eligible_active` is true and `days_in_current_stage > 14`.
- `assert_requires_follow_up_consistency`: Enforces exact parity between `requires_follow_up` and (`is_eligible_active` AND (`is_stale` OR `overdue_task_count > 0` OR `not has_recent_follow_up`)).
- `assert_task_counts_non_negative_and_bounded`: Verifies `0 <= overdue_task_count <= open_task_count`.

---

## 4. Key Findings, Limitations & Recommended Follow-up

### Key Findings
- **Late-stage bottleneck:** **79.3% (\$849K of \$1,070K)** of eligible active pipeline is stale, including **100%** of eligible `Proposal` (**\$535K**, avg `33.0` days) and `Negotiation` (**\$269K**, avg `34.0` days) deals. Two deals—**Wide World Importers (\$300K, 52d)** and **Fabrikam platform (\$210K, 51d)**—account for **60%** of stale pipeline dollars.
- **Hidden ownership/hygiene risk:** An additional **\$435K across 5 active-stage deals** is excluded from eligible active pipeline due to inactive owners (`OPP-007` \$92K, `OPP-012` \$76K), an orphaned owner (`OPP-013` \$64K), or non-eligible owner roles (`OPP-009` \$175K Account Executive, `OPP-008` \$28K SDR).

### Limitations & Recommended Next Steps
1. **Point-in-time snapshot vs. trend analysis:** `fct_sales_pipeline_health` reflects a single snapshot (`2026-08-21`). In production, replace the fixed `reporting_date` variable with a dynamic execution date and add a daily snapshot model to track `stale_pipeline_rate` over time.
2. **CRM data hygiene:** Audit and reassign active deals owned by inactive or missing reps (`OPP-007`, `OPP-012`, `OPP-013`), clarify whether `Discovery` (`OPP-019`, \$132K) should be mapped to `active`, and backfill `amount` on `OPP-010`.
3. **Minor model & governance hardening:** Gate `follow_up_reason` on `requires_follow_up` (currently it populates trigger text on ineligible rows as well, requiring the dashboard queue to filter on `requires_follow_up = true`), add `relationships` and source freshness checks on raw sources, and connect BI directly to the dbt Semantic Layer / MetricFlow API in production to eliminate duplicated metric definitions.
