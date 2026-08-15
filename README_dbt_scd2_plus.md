# Slowly Changing Dimension Type 2 (SCD2) Custom Materialization for dbt

`dbt_scd2_plus` provides an advanced Slowly Changing Dimension Type 2 custom materialization for dbt.

It combines concepts from dbt's **check** and **timestamp** snapshot strategies while adding support for batch historical loads, out-of-order records, Type I attributes, current-version attributes, validation tests, and SCD2 maintenance utilities.

## Features

The `scd2_plus` materialization supports:

- Creating a new SCD2 version when one or more columns configured in `check_cols` change.
- Using an `updated_at` column to determine the effective period of each version.
- Initial historical or batch loads containing multiple versions of the same entity.
- Deduplication of records having the same `unique_key` and `updated_at`.
- Optional `loaded_at` handling to deterministically resolve records with the same `unique_key` and `updated_at` but different values.
- Incremental processing after the initial history table has been created.
- Out-of-order and backdated source records.
- Kimball Type I attributes through `punch_thru_cols`.
- Attributes updated only on the latest version through `update_cols`.
- Configurable SCD2 service-column names.
- Configurable minimum `valid_from` and maximum `valid_to` values.
- Consistent batch timestamps through an optional `loaddate`.
- Validation of SCD2 effective-date ranges.
- Validation that the current SCD2 state matches the current transformed source.
- Detection of consecutive history rows with identical `scd_hash`.
- A maintenance macro for collapsing consecutive duplicate history versions.
- A utility macro for displaying the generated `scd_hash` expression.
- An `is_scd2_update_run()` macro for logic that should execute only when an existing SCD2 table is being incrementally updated.

## Supported databases

The package has been used with:

- Redshift
- Snowflake
- PostgreSQL

BigQuery has not been tested.

## Installation

Add the package to `packages.yml`:

```
packages:
  - git: "https://github.com/KaterynaD/dbt_scd2_plus"

```

Then run:

```
dbt deps

```

---

# SCD2 Behavior

## Type II attributes: `check_cols`

Columns listed in `check_cols` determine whether a new history version must be created.

The package calculates an MD5 `scd_hash` from these columns using dbt's `snapshot_hash_arguments` macro.

For example:

```
check_cols=['label', 'amount']

```

A change to either `label` or `amount` results in a new SCD2 version.

## Type I attributes: `punch_thru_cols`

Columns configured in `punch_thru_cols` are updated across **all versions** of the entity.

These are useful for corrections or attributes for which historical values do not need to be preserved.

## Current-version attributes: `update_cols`

Columns configured in `update_cols` are updated only in the **latest version** of an entity.

Changes to these columns do not create a new SCD2 version.

## Effective dates

`updated_at` determines when a version becomes effective.

By default:

- the first version begins at its first `updated_at`;
- the current version has `valid_to = NULL`.

Both behaviors can be customized.

For example:

```
scd_valid_from_min_date='1900-01-01',
scd_valid_to_max_date='3000-01-01'

```

Using a future maximum date can simplify joins between fact tables and the SCD2 table because the current version does not require special `NULL` handling.

## Out-of-order records

`scd2_plus` supports records that arrive after a later version has already been processed.

For example, assume history already contains:

```
2026-01-01 ---------------- 2026-04-01
2026-04-01 ---------------- current

```

If a new source version later arrives with an effective `updated_at` of `2026-02-15`, the existing history is adjusted so the new version can be inserted into the correct historical position.

This allows the materialization to process backdated changes instead of assuming that source records always arrive in chronological order.

## Duplicate source records and `loaded_at`

A batch can contain multiple records with the same:

- `unique_key`
- `updated_at`

If the records have different business values, `loaded_at` can be configured to identify the most recently loaded representation.

Without `loaded_at`, one of these duplicate records may be selected unpredictably.

---

# Model Configuration

## Minimum configuration

```
{{ config(
    materialized='scd2_plus',

    unique_key='id',
    updated_at='SourceSystem_UpdatedDate',

    check_cols=['label', 'amount']
) }}

select
    id,
    label,
    amount,
    SourceSystem_UpdatedDate
from {{ source('dwh', 'scd2_plus_staging_data') }}

```

## Full configuration example

```
{{ config(
    materialized='scd2_plus',

    unique_key='id',

    check_cols=['label', 'amount'],
    punch_thru_cols=['name', 'birthdayDate'],
    update_cols=['description'],

    updated_at='SourceSystem_UpdatedDate',
    loaded_at='Staging_LoadDate',

    loaddate=var('loaddate'),

    scd_id_col_name='component_id',
    scd_valid_from_col_name='valid_from_dt',
    scd_valid_to_col_name='valid_to_dt',
    scd_record_version_col_name='version',
    scd_loaddate_col_name='loaded_at',
    scd_updatedate_col_name='updated_at',

    scd_valid_from_min_date='1900-01-01',
    scd_valid_to_max_date='3000-01-01'
) }}

select
    id,
    name,
    label,
    amount,
    birthdayDate,
    description,
    SourceSystem_UpdatedDate,
    Staging_LoadDate
from {{ source('dwh', 'scd2_plus_staging_data') }}

```

If `loaddate` is used, it can be defined in `dbt_project.yml`:

```
vars:
  loaddate: "1900-01-01"

```

---

# dbt 1.12+ Configuration

The package supports dbt 1.12 configuration using model `meta` and test `arguments`.

SCD2 configuration can be defined in model metadata where appropriate.

Tests should use the dbt 1.12 `arguments` structure:

```
data_tests:
  - dbt_scd2_plus.scd2_plus_validation:
      arguments:
        unique_key: id
        scd_valid_from_col_name: valid_from_dt
        scd_valid_to_col_name: valid_to_dt

```

---

# Generated SCD2 Columns

Every `scd2_plus` table contains service columns in addition to the configured business columns.

| PurposeDefault column  |                  |
| ---------------------- | ---------------- |
| SCD2 surrogate key     | `scd_id`         |
| Version start          | `valid_from`     |
| Version end            | `valid_to`       |
| Version number         | `record_version` |
| Initial load timestamp | `loaddate`       |
| Last update timestamp  | `updatedate`     |
| Check-column hash      | `scd_hash`       |

The names of all service columns except `scd_hash` can be customized.

The SCD2 surrogate key is generated from `unique_key` and `updated_at`.

`scd_hash` is generated from the values in `check_cols` and is used to determine whether the Type II state has changed.

Only columns configured through:

- `unique_key`
- `updated_at`
- `check_cols`
- `punch_thru_cols`
- `update_cols`

are included in the SCD2 target table. Other columns returned by the model query are ignored by the materialization.

---

# Validation Tests

The package provides three SCD2-specific data tests.

## `scd2_plus_validation`

Validates the effective-date structure of the history table.

It detects problems such as:

- `valid_from > valid_to`
- gaps between consecutive versions
- overlapping or inconsistent effective periods

Example:

```
data_tests:
  - dbt_scd2_plus.scd2_plus_validation:
      arguments:
        unique_key: id
        scd_valid_from_col_name: valid_from_dt
        scd_valid_to_col_name: valid_to_dt

```

## `no_consecutive_duplicate_scd_hash`

Detects consecutive versions of the same entity that contain the same `scd_hash`.

Consecutive versions with identical hashes normally indicate that two history rows represent the same Type II state and can potentially be collapsed into one version.

Example:

```
data_tests:
  - dbt_scd2_plus.no_consecutive_duplicate_scd_hash:
      arguments:
        unique_key: id
        scd_record_version_col_name: version

```

The default version column is `record_version`.

## `scd2_current_matches_source`

Validates that the **current version** of each SCD2 entity matches the current transformed source data.

Example:

```
data_tests:
  - dbt_scd2_plus.scd2_current_matches_source:
      arguments:
        source_model: int_scd2_plus_full_config_incremental_load
        unique_key: id
        scd_valid_to_col_name: valid_to_dt
        scd_valid_to_max_date: '3000-01-01'
        check_cols:
          - label
          - amount

```

The test:

1. Selects the current history version.
2. Recalculates `scd_hash` from `check_cols` in the source model.
3. Compares the source hash with the stored history hash.
4. Reports current source records that are missing from history or have a different hash.

If `scd_valid_to_max_date` is not provided, the test considers records with `valid_to IS NULL` to be current.

### Intermediate model requirement

An intermediate model should be used when `scd2_current_matches_source` is enabled.

The intermediate model contains all transformations required by the SCD2 model and becomes the common source for both:

- the SCD2 materialization;
- `scd2_current_matches_source`.

For example:

```
{{ config(materialized='ephemeral') }}

select
    employee_id,
    name,
    user_role,
    case when is_active then 1 else 0 end as is_active,
    department,
    title,
    last_modified_date
from {{ ref('dim_employee') }}

```

The SCD2 model then becomes:

```
select *
from {{ ref('int_employee_history') }}

```

And the same intermediate model is supplied to the test:

```
- dbt_scd2_plus.scd2_current_matches_source:
    arguments:
      source_model: int_employee_history
      unique_key: employee_id
      scd_valid_to_col_name: valid_to
      scd_valid_to_max_date: '3000-01-01'
      check_cols:
        - name
        - user_role
        - is_active
        - department
        - title

```

This is important because the test must calculate its hash from **exactly the same transformed values** that are supplied to the SCD2 materialization.

See the design recommendations for additional guidance.

---

# Utility and Maintenance Macros

## `print_scd_hash`

`print_scd_hash` displays the `check_cols` configured for an SCD2 model and the SQL expression used to calculate its hash.

This is particularly useful when:

- troubleshooting unexpected SCD2 versions;
- comparing hashes;
- adding a new column to `check_cols`;
- preparing a historical `scd_hash` update.

Run:

```
dbt run-operation print_scd_hash \
  --args '{model_name: dim_employee_history}'

```

The output includes:

```
Model: dim_employee_history
check_cols: name, user_role, is_active, department

md5(...)

```

This avoids manually reconstructing the hash expression.

## `collapse_consecutive_scd_hash`

The `collapse_consecutive_scd_hash` macro repairs a history table containing consecutive versions with identical `scd_hash` values.

It combines each consecutive group into one version by:

- retaining one source row for the group;
- using the earliest `valid_from`;
- using the latest `valid_to`;
- recalculating `record_version`;
- rebuilding the SCD2 table.

Example:

```
dbt run-operation collapse_consecutive_scd_hash \
  --args '{
    model_name: dim_employee_history,
    unique_key: employee_id,
    scd_valid_from_col_name: valid_from,
    scd_valid_to_col_name: valid_to,
    scd_record_version_col_name: record_version
  }'

```

The `no_consecutive_duplicate_scd_hash` test can be used to identify this condition before or after running the repair macro.

Because this macro rebuilds the target history table, it should be treated as a maintenance operation and tested before running against production data.

## `is_scd2_update_run`

`is_scd2_update_run()` provides behavior similar to dbt's `is_incremental()` for the `scd2_plus` custom materialization.

It returns `true` when:

- the target relation already exists;
- the target relation is a table;
- the current execution is not a full refresh.

Example:

```
{% if dbt_scd2_plus.is_scd2_update_run() %}

    -- logic needed only when updating
    -- an existing SCD2 history table

{% endif %}

```

This is useful when model SQL must behave differently during the initial history-table creation and subsequent SCD2 update runs.

---

# Design Recommendations

## Use an intermediate model

When using `scd2_current_matches_source`, create an intermediate model containing all transformations used by the SCD2 model.

Prefer an `ephemeral` model unless the transformed data needs to be persisted for another reason.

This keeps the SCD2 model simple and ensures that history creation and validation operate on exactly the same representation of the source.

## Normalize values used in `check_cols`

`scd_hash` is based on the string representation of values in `check_cols`.

Two values that are logically equivalent but have different string representations can therefore produce different hashes.

Pay particular attention to:

- numeric precision and scale;
- floating-point values;
- Boolean representation;
- timestamps and other values whose textual representation may vary between database platforms or transformations.

Normalize these values before they reach the SCD2 model.

### Numeric values

For example, instead of passing high-precision or floating-point currency values directly into `check_cols`, normalize them to the precision required by the business model.

Example:

```
round(amount, 2)::numeric(16,2) as amount

```

For rates:

```
round(discount_rate, 4)::numeric(16,4) as discount_rate

```

The exact precision should be based on the data being modeled.

### Boolean values

On databases where Boolean-to-`varchar` conversion used by the hash expression is problematic, normalize Boolean values in the intermediate model.

For example:

```
case when is_active then 1 else 0 end as is_active

```

---

# Adding or Removing Columns

`scd2_plus` does **not** automatically alter an existing target table when the model structure changes.

Adding or removing SCD2 columns therefore requires explicit database migration.

## Adding a column

When adding a new column:

1. Add the column to the model query.
2. Add it to the appropriate `check_cols`, `punch_thru_cols`, or `update_cols` configuration.
3. Add the physical column to the existing history table.
4. Populate historical values if required.
5. If the new column belongs to `check_cols`, consider recalculating historical `scd_hash` values before the next SCD2 run.

Use `print_scd_hash` to obtain the hash expression used by the model.

Recalculating the historical hash prevents the addition of a new `check_cols` column itself from unnecessarily creating a new version when the historical state is already known.

## Removing a column

Removing a column also requires explicit migration.

Depending on the requirement, you can either:

- stop using the column while leaving it physically present in the history table; or
- remove it from the model configuration and physically alter the target table.

If a `check_cols` column is changed or removed, historical `scd_hash` values may also need to be recalculated so that existing history remains consistent with the new hash definition.

---

# Important Limitations

## Model contracts

`scd2_plus` does not support enforced dbt model contracts.

You can still document columns, constraints, and tests in YAML, but use:

```
config:
  contract:
    enforced: false

```

## Schema changes

The materialization does not automatically:

- add new columns to an existing history table;
- remove obsolete columns;
- migrate existing historical values.

Schema changes should be treated as explicit SCD2 migrations.

## Soft deletes

The materialization does not handle source-system soft deletes.

## `scd_hash` definition changes

Changing `check_cols` changes the definition of `scd_hash`.

This should be treated as a history-model migration rather than an ordinary model change.

Use `print_scd_hash` to inspect the new expression and determine whether historical hashes should be recalculated.

---

# Recommended Model Structure

A typical project structure is:

```
models/
├── intermediate/
│   └── int_employee_history.sql
├── dimensions/
│   └── dim_employee_history.sql
└── schema.yml

```

### Intermediate model

```
{{ config(materialized='ephemeral') }}

select
    employee_id,
    name,
    user_role,
    case when is_active then 1 else 0 end as is_active,
    department,
    title,
    last_modified_date
from {{ ref('dim_employee') }}

```

### SCD2 model

```
{{ config(
    materialized='scd2_plus',

    unique_key='employee_id',
    updated_at='last_modified_date',

    check_cols=[
        'name',
        'user_role',
        'is_active',
        'department',
        'title'
    ],

    scd_valid_to_max_date='3000-01-01'
) }}

select *
from {{ ref('int_employee_history') }}

```

### Schema tests

```
models:
  - name: dim_employee_history

    config:
      contract:
        enforced: false

    data_tests:
      - dbt_scd2_plus.scd2_plus_validation:
          arguments:
            unique_key: employee_id
            scd_valid_from_col_name: valid_from
            scd_valid_to_col_name: valid_to

      - dbt_scd2_plus.scd2_current_matches_source:
          arguments:
            source_model: int_employee_history
            unique_key: employee_id
            scd_valid_to_col_name: valid_to
            scd_valid_to_max_date: '3000-01-01'
            check_cols:
              - name
              - user_role
              - is_active
              - department
              - title

      - dbt_scd2_plus.no_consecutive_duplicate_scd_hash:
          arguments:
            unique_key: employee_id
            scd_record_version_col_name: record_version

    columns:
      - name: scd_id
        data_tests:
          - unique
          - not_null

      - name: scd_hash
        data_tests:
          - not_null

```

---

# Running the Model

Build the SCD2 model:

```
dbt run --select dim_employee_history

```

Run its tests:

```
dbt test --select dim_employee_history

```

Or build and test together:

```
dbt build --select dim_employee_history

```

---

# Data Transformation Example

The example data included with the package demonstrates:

- initial historical loading;
- incremental loading;
- duplicate source records;
- use of `loaded_at`;
- Type I `punch_thru_cols`;
- latest-version `update_cols`;
- Type II `check_cols`;
- out-of-order/backdated records.

When `loaded_at` is configured, both historical batch loading and incremental loading can deterministically select the latest representation of duplicate source records.

Without `loaded_at`, duplicate rows having the same `unique_key` and `updated_at` but different values cannot be deterministically ordered.

See the example models and sample data included in the repository for complete examples.