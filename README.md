# Sales Pipeline Health & Follow-up Analytics (`dbt` + BigQuery)

An end-to-end analytics engineering project that transforms raw, messy CRM exports into a governed, tested BigQuery data mart, a **dbt Semantic Layer** (MetricFlow), and an executive **Looker Studio** dashboard for identifying stale deals and prioritizing sales follow-ups.

**Tech Stack:** `dbt Core 1.12.8` · `dbt-bigquery 1.12.5` · `Google BigQuery` · `dbt Semantic Layer (MetricFlow)` · `Looker Studio` · `Python 3.12`

- **Live Dashboard:** [Sales Pipeline Follow-up Dashboard (Looker Studio)](https://lookerstudio.google.com/reporting/6c615d38-1890-4fec-a047-7d7b34e745b2)

![Sales Pipeline Follow-up Dashboard](dashboard_preview.png)

---

## Business Problem & Scope

Sales leaders often struggle to separate **real late-stage deal risk** from **CRM hygiene noise** (test records, inactive reps, unmapped stages, and orphaned tasks). This project builds a reproducible, auditable pipeline-health layer that retains every opportunity with explicit eligibility and risk flags—giving RevOps and Sales Leadership both a clean active pipeline view and visibility into excluded deals.

> **Note on Data:** This project uses a **synthetic/sample CRM dataset** (4 CSV seeds, 102 raw rows) with a deterministic snapshot date of `2026-08-21` (one day after the latest observed activity on `2026-08-20`) so all metrics and tests remain reproducible across runs.

---

## Headline Findings

| Metric | Value | Notes |
| --- | ---: | --- |
| **Eligible Active Pipeline** | **\$1,070,000** | 10 opportunities (active stage, non-test, active Sales Rep/Manager) |
| **Stale Pipeline (>14d in stage)** | **\$849,000** | 7 opportunities (including 1 deal with a missing amount) |
| **Stale Pipeline Rate** | **79.35%** | `stale_pipeline_amount / eligible_active_pipeline_amount` |
| **Pipeline Requiring Follow-up** | **\$849,000** | Eligible active deals that are stale, overdue on tasks, or lack recent follow-up |
| **Excluded Active-Stage Risk** | **\$435,000** | 5 active-stage deals excluded due to inactive, missing, or non-eligible owners |

- **Late-stage bottleneck:** **100%** of eligible `Proposal` (**\$535K**, avg `33.0` days) and `Negotiation` (**\$269K**, avg `34.0` days) pipeline is stale. Two deals—**Wide World Importers (\$300K, 52d)** and **Fabrikam platform (\$210K, 51d)**—account for **60%** of stale pipeline dollars.
- **Hidden ownership & hygiene risk:** **\$435K** across 5 active-stage deals is excluded from eligible active pipeline due to inactive owners (`OPP-007` \$92K, `OPP-012` \$76K), an orphaned owner (`OPP-013` \$64K), or non-eligible owner roles (`OPP-009` \$175K Account Executive, `OPP-008` \$28K SDR).

---

## Architecture & Data Lineage

A three-layer dbt architecture isolates raw cleanup, enforces **1:1 grain** prior to joining, and preserves full row-level auditability in the final mart:

```mermaid
flowchart LR
    subgraph Seeds["Seeds (4 CSVs, 102 rows)"]
        S1["src_crm_opportunities (20)"]
        S2["src_sales_people (13)"]
        S3["src_opportunity_stage_history (41)"]
        S4["src_crm_tasks (28)"]
    end

    subgraph Staging["Staging (views)"]
        STG1["stg_crm_opportunities"]
        STG2["stg_sales_people"]
        STG3["stg_opportunity_stage_history"]
        STG4["stg_crm_tasks"]
    end

    subgraph Intermediate["Intermediate (views)"]
        INT1["int_opportunity_latest_stage<br/>1 row / opp"]
        INT2["int_opportunity_task_summary<br/>1 row / opp"]
    end

    subgraph Marts["Marts (tables)"]
        FCT["fct_sales_pipeline_health<br/>1 row / opp (20 rows)"]
        TS["metricflow_time_spine<br/>2025–2027 daily"]
    end

    subgraph Governance["Semantic Layer & BI"]
        SM["sales_pipeline_health<br/>(5 metrics)"]
        EXP["Looker Studio<br/>Dashboard"]
    end

    S1 --> STG1
    S2 --> STG2
    S3 --> STG3
    S4 --> STG4

    STG3 --> INT1
    STG4 --> INT2

    STG1 --> FCT
    STG2 --> FCT
    INT1 --> FCT
    INT2 --> FCT

    FCT --> SM
    TS --> SM
    SM --> EXP
    FCT --> EXP
```

### Layer Breakdown
- **Staging (`models/staging/`, `view`):** Casts `amount` to `NUMERIC`, extracts `created_date`, standardizes employee attributes (`owner_id`, `owner_name`, `owner_role`, `team_lead`, `is_owner_active`), trims text fields, and normalizes blank `opportunity_id` values in tasks via `nullif(trim(opportunity_id), '')`.
- **Intermediate (`models/intermediate/`, `view`):**
  - `int_opportunity_latest_stage`: Deduplicates stage history to 1 row per `opportunity_id` with `qualify row_number() over (partition by opportunity_id order by changed_at desc, stage_event_id desc) = 1` and maps stages to `pipeline_category` (`active`, `on_hold`, `won`, `lost`, `unknown`).
  - `int_opportunity_task_summary`: Filters orphan tasks (`where opportunity_id is not null`), aggregates `open_task_count`, `overdue_task_count`, and `completed_task_count` to 1 row per `opportunity_id`, and derives `latest_task_activity_at` (latest `completed_at` if completed tasks exist, else latest `created_at`).
- **Marts (`models/marts/`, `table`):**
  - `fct_sales_pipeline_health` (**1 row per `opportunity_id`, 20 rows**): Preserves all opportunities via `LEFT JOIN` and computes `days_in_current_stage`, `days_since_last_task_activity`, `is_eligible_active`, `is_stale`, `has_recent_follow_up`, `requires_follow_up`, and a semicolon-delimited `follow_up_reason`.
  - `metricflow_time_spine`: Daily calendar spine (`2025-01-01` to `2027-12-31`) supporting dbt 1.12 Semantic Layer validation.

---

## Semantic Layer & Metrics

Defined in [`models/marts/_semantic_models.yml`](models/marts/_semantic_models.yml) (`sales_pipeline_health`, primary entity `opportunity`, default time dimension `created_date`, 10 dimensions, 4 measures) and linked to the dashboard exposure in [`models/marts/_exposures.yml`](models/marts/_exposures.yml):

| Metric | Type | Definition | Value |
| --- | --- | --- | ---: |
| `eligible_active_pipeline_amount` | Simple | Sum of `amount` where `is_eligible_active = true` | **\$1,070,000** |
| `stale_pipeline_amount` | Simple | Sum of `amount` where `is_stale = true` (>14d in stage) | **\$849,000** |
| `stale_opportunity_count` | Simple | Count of opportunities where `is_stale = true` | **7** |
| `stale_pipeline_rate` | Ratio | `stale_pipeline_amount / eligible_active_pipeline_amount` | **79.35%** |
| `pipeline_requiring_follow_up_amount` | Simple | Sum of `amount` where `requires_follow_up = true` (stale, overdue tasks, or no recent follow-up) | **\$849,000** |

---

## Edge Cases Handled

| Scenario | Record(s) | Handling |
| --- | --- | --- |
| **Deterministic snapshot date** | Project var | Fixed `reporting_date: '2026-08-21'` in `dbt_project.yml` so age/overdue flags are reproducible |
| **Full opportunity retention** | All 20 opps | Test, closed, on-hold, unmapped, and invalid-owner rows stay in the mart with explicit flags |
| **Same-timestamp stage tie** | `OPP-020` | Events `1040` (`Proposal`) and `1041` (`Negotiation`) share `2026-08-04 09:30:00`; resolved deterministically via `stage_event_id desc` (`Negotiation`) |
| **Orphan tasks** | `T025`, `T026` | Blank `opportunity_id` coerced to `NULL` in staging and excluded in intermediate aggregation |
| **Orphan owner** | `OPP-013` (`E404`) | Preserved via `LEFT JOIN` with `coalesce(sp.is_owner_active, false)` so `is_eligible_active = false` |
| **Unmapped stage** | `OPP-019` (`Discovery`) | Mapped cleanly to `pipeline_category = 'unknown'` |
| **Missing amount** | `OPP-010` | Eligible & stale (`18`d in `Qualified`); counted in `stale_opportunity_count` (`7`) while contributing `NULL`/`0` to dollar sums |

---

## Testing & Validation

All checks pass cleanly against BigQuery (`sales_pipeline_dev`, `US`):

| Command | Result | Details |
| --- | --- | --- |
| `dbt debug` | **Passed** | Profile, project config, `git`, and live BigQuery OAuth connection OK |
| `dbt parse` | **Passed** | Validated 8 models, 4 seeds, 39 tests, 1 semantic model, 5 metrics, 1 exposure |
| `dbt build` | **Passed** (`46.56s`) | `PASS=51`, `WARN=0`, `ERROR=0`, `NO-OP=1`, `TOTAL=52` (exposure `NO-OP`) |
| `dbt test` | **Passed** (`25.04s`) | `PASS=39`, `WARN=0`, `ERROR=0` (35 schema tests + 4 singular business-logic tests) |

**Singular business-logic tests ([`tests/`](tests/)):**
- `assert_mart_row_count_matches_opportunities`: Enforces 1:1 row-count parity between `fct_sales_pipeline_health` and `stg_crm_opportunities`.
- `assert_stale_implies_eligible_and_over_14d`: Verifies `is_stale` only triggers when `is_eligible_active = true` and `days_in_current_stage > 14`.
- `assert_requires_follow_up_consistency`: Enforces exact parity between `requires_follow_up` and `is_eligible_active AND (is_stale OR overdue_task_count > 0 OR NOT has_recent_follow_up)`.
- `assert_task_counts_non_negative_and_bounded`: Verifies `0 <= overdue_task_count <= open_task_count`.

---

## Limitations & Production Roadmap

1. **Snapshot vs. trend history:** Replace the fixed `reporting_date` variable with a dynamic execution date and add a daily dbt snapshot to track `stale_pipeline_rate` trends over time.
2. **CRM data hygiene:** Audit and reassign active deals owned by inactive/missing reps (`OPP-007`, `OPP-012`, `OPP-013`), confirm whether `Discovery` (`OPP-019`, \$132K) belongs in `active`, and backfill `amount` on `OPP-010`.
3. **Governance hardening:** Gate `follow_up_reason` on `requires_follow_up = true` (currently trigger text also populates on ineligible rows), add `relationships` and source freshness checks on raw sources, and connect BI directly to the dbt Semantic Layer / MetricFlow API to avoid duplicating metric logic.

---

## Project Structure

```text
sales_pipeline/
├── dbt_project.yml
├── dashboard_preview.png   # Looker Studio dashboard preview
├── seeds/                  # 4 raw CRM CSV files (102 rows)
├── models/
│   ├── staging/            # Raw cleanup & standardization views + _staging.yml
│   ├── intermediate/       # 1:1 grain deduplication & task rollups + _intermediate.yml
│   └── marts/              # fct_sales_pipeline_health, time spine, semantic models & exposure
└── tests/                  # 4 singular business-logic SQL tests
```

---

## Quick Start (Run Locally)

**Prerequisites:** Python `3.10+` (`3.12` recommended), Google Cloud SDK (`gcloud`), and a BigQuery-enabled GCP project.

1. **Clone and set up the virtual environment**
   ```bash
   git clone https://github.com/reyan145/sales_pipeline.git
   cd sales_pipeline
   python3.12 -m venv .venv
   source .venv/bin/activate
   pip install dbt-core==1.12.8 dbt-bigquery==1.12.5
   ```

2. **Authenticate with Google Cloud**
   ```bash
   gcloud auth application-default login
   gcloud auth application-default set-quota-project <your-gcp-project-id>
   ```

3. **Configure `~/.dbt/profiles.yml`**
   ```yaml
   sales_pipeline:
     target: dev
     outputs:
       dev:
         type: bigquery
         method: oauth
         project: <your-gcp-project-id>
         dataset: sales_pipeline_dev
         location: US
         priority: interactive
         threads: 4
   ```

4. **Verify, build, and test**
   ```bash
   dbt debug
   dbt build
   dbt test
   dbt docs generate && dbt docs serve
   ```
