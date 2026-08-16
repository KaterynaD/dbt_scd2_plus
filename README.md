# Slowly Changing Dimension Type 2 (scd2) Custom Materialization dbt Package

## What does this dbt package do?

This DBT package provides a materialization that builds advanced version of slowly changing dimension type 2 (SCD2):

- A new record is added if there is a change in **check_cols** column list like it's done in the original Check dbt snapshot strategy.
- It uses **updated_at** column like in the original Timestamp dbt snapshot strategy to define the time limits when a record is valid (valid_from - valid_to columns).
- You can load data in a batch like one-time, historical, initial load. The batch may contain several versions of the same entity or even duplicates (the same **unique_key** and **updated_at**). There is a deduplication embedded in the logic.
- If there is not a complete duplicate record (the same **unique_key** and **updated_at** but different **check_cols**), the logic can use **loaded_at** (data loaded in a staging area timestamp) to update **check_cols** with most recent known values.
- The dimension is loaded incrementally. It means, if a target table does not exist, it's created from the first data batch/row. Otherwise, new records are inserted and existing updated if needed.
- The load process supports **_out of order_** transactions. It means, if there is already an entity version in the dimension for a specific time period and later, you receive in your staging area, a new version of the same entity for the part of the existing time period (change in a past, already loaded data), the existing record in the dimension must be split in 2.
- Along with Kimball Type II setting in **check_cols** , you can configure Kimball Type I setting in **punch_thru_cols** column list. These attributes in **all** dimension record versions are updated.
- **update_cols** column lists are updated only in the **last** dimension record version.
- **LoadDate** and **UpdateDate** can be populated from **loaddate** value provided (variable), if you want to have the same timestamp in all your models or generated in the macros now() timestamp if nothing was configured.
- The first entity record **valid_from** in the dimension can be the first **updated_at** value (default) or any timestamp you provide in **scd_valid_from_min_date** . Setting **scd_valid_from_min_date** to **1900-01-01** allows to use the first entity record in a fact table transaction with transaction dates before the entity first **updated_at** value e.g. before the entity was born. You can use any date older then the oldest possible **updated_at** value.
- The last entities record  **valid_to** value in the dimension is **NULL** by default, but you can override it with **scd_valid_to_max_date** . Setting **scd_valid_to_max_date** to something like **3000-01-01** will simplify joining fact records to the dimension avoiding **NULLs** in joins. You can use any date in a future after the latest possible **updated_at** value.
- The materialization does not handle soft deletes and does not attempt to adjust the table structure for new or deleted columns in the query. (See also below)
- **scd_plus** custom materialization does **not** support **Model Contract**.
- The package includes **scd2_plus_validation** test to check consistency in **valid_from** and **valid_to**. It validates that there are no gaps or intersections between version periods for an entity.
- **scd2_current_matches_source** test validates that the current SCD2 record matches the current source data based on **check_cols**.
- **no_consecutive_duplicate_scd_hash** test validates that there are no consecutive versions of the same entity with the same **scd_hash**.
- **collapse_consecutive_scd_hash** macro can be used to fix consecutive SCD2 versions with the same **scd_hash** by joining them into a single version.
- **print_scd_hash** macro prints the SQL expression used to build **scd_hash** from **check_cols**. It is useful for troubleshooting and when **check_cols** configuration changes.
- **is_scd2_update_run()** macro provides functionality similar to dbt **is_incremental()** for the **scd2_plus** materialization.

Only columns configured in **unique_key, updated_at**, **check_cols** , **punch_thru_cols**  and **update_cols** will be added in the target table. If there are other columns in the selects statement provided, they will be ignored.

Each **scd2_plus** materialized dimension always has these service columns:

- Dimension surrogate key (varchar(50)) is a combination of **unique_key** and **updated_at**. It's **scd_id** by default, but can be configured in **scd_id_col_name**. 
- Dimension record version **start** timestamp is **valid_from** by default, but can be customized in **scd_valid_from_col_name**.
- Dimension record version **end** timestamp is **valid_to** by default, but can be customized in **scd_valid_to_col_name**.
- Dimension record version **ordering number** is **record_version** (integer) by default and custom column name can be configured in **scd_record_version_col_name**.
- Data loaded in a record at **LoadDate** timestamp, customizable in **scd_loaddate_col_name**.
- Data updated in a record at **UpdateDate** timestamp, customizable in **scd_updatedate_col_name**.
- **scd_hash** column (varchar(50)) is used to track changes in check_cols.

## How do I use the dbt package?

### Step 1: Prerequisites

To use this dbt package, you must have the following

- Snowflake, Redshift or PostgreSQL destination. I did not test the materialization in BigQuery, but most likely it will work.
- Staging data with a unique key and updated at columns, and, of course, columns to track history.
- dbt 1.12.0 or later is supported. dbt 1.12 syntax with **arguments** for generic data tests and **config.meta** for model metadata is supported.


### Step 2: Install the package

Include  dbt_scd2_plus package  in your packages.yml file.

```yaml
packages:
  - git: "https://github.com/KaterynaD/dbt_scd2_plus"
```

and run

```bash
dbt deps 
```

### Step 3: Configure model

**Minimum configuration** 

```yaml
{{ config(
    materialized='scd2_plus',

    meta={
        'unique_key': 'id',
        'check_cols': ['label', 'amount'],
        'updated_at': 'SourceSystem_UpdatedDate'
    }
) }}

select 
    id,
    label,
    amount,
    SourceSystem_UpdatedDate
from {{ source('dwh', 'scd2_plus_staging_data') }}
order by id, SourceSystem_UpdatedDate

```

**Full customization** 

```yaml
{{ config(
    materialized='scd2_plus',

    meta={
        'unique_key': 'id',

        'check_cols': ['label', 'amount'],
        'punch_thru_cols': ['name', 'birthdayDate'],
        'update_cols': ['description'],

        'updated_at': 'SourceSystem_UpdatedDate',
        'loaded_at': 'Staging_LoadDate',

        'loaddate': var('loaddate'),

        'scd_id_col_name': 'component_id',
        'scd_valid_from_col_name': 'valid_from_dt',
        'scd_valid_to_col_name': 'valid_to_dt',
        'scd_record_version_col_name': 'version',
        'scd_loaddate_col_name': 'loaded_at',
        'scd_updatedate_col_name': 'updated_at',

        'scd_valid_from_min_date': '1900-01-01',
        'scd_valid_to_max_date': '3000-01-01'
    }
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
where (
    Staging_LoadDate = '{{ var("loaddate") }}'
    or '{{ var("loaddate") }}' = '1900-01-01'
)
order by id, SourceSystem_UpdatedDate, Staging_LoadDate

```
_Do not forget to add_ **_loaddate_** _variable in dbt_project.yml._

vars:

loaddate: "1900-01-01"

### Step 4: Add tests

There are three SCD2-specific tests included in the package.

#### scd2_plus_validation

**scd2_plus_validation** checks consistency in **valid_from** and **valid_to**. There should be no gaps or intersections between version periods for an entity.

If non-default column names are configured in **scd_valid_from_col_name** and **scd_valid_to_col_name**, they should also be specified in the test.

```yaml
models:
  - name: dim_scd2_plus_full_config
    data_tests:
      - dbt_scd2_plus.scd2_plus_validation:
          arguments:
            unique_key: id
            scd_valid_from_col_name: valid_from_dt
            scd_valid_to_col_name: valid_to_dt
```

#### no_consecutive_duplicate_scd_hash

**no_consecutive_duplicate_scd_hash** checks that there are no consecutive versions of the same entity with the same **scd_hash**.

Consecutive records with the same **scd_hash** have the same values in **check_cols** and normally should be represented by a single SCD2 version.

```yaml
models:
  - name: dim_scd2_plus_full_config
    data_tests:
      - dbt_scd2_plus.no_consecutive_duplicate_scd_hash:
          arguments:
            unique_key: id
            scd_record_version_col_name: version
```

If the default **record_version** column name is used, **scd_record_version_col_name** does not need to be specified.

The **collapse_consecutive_scd_hash** macro can be used to fix records identified by this test.

#### scd2_current_matches_source

**scd2_current_matches_source** checks that the current SCD2 record matches the current source data based on **check_cols**.

```yaml
models:
  - name: dim_scd2_plus_full_config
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

The test calculates **scd_hash** from **check_cols** in **source_model** using the same hashing logic as the SCD2 materialization and compares it with **scd_hash** in the current SCD2 record.

If **scd_valid_to_max_date** is configured in the SCD2 model, the same value should be provided to the test.

If the current SCD2 record has `NULL` in **valid_to**, **scd_valid_to_max_date** does not need to be specified.

An intermediate model is required when **scd2_current_matches_source** is used. See **Design Recommendations** below.

Out of the box, the dbt **unique** test is also recommended for the dimension surrogate key column (**scd_id**).


### Step 5: Run dbt

```bash
dbt run
```
### Step 6: Run test

```bash
dbt test
```
## Data Transformation Examples

### Staging Data

Sample staging data consists of 3 entities and 4 types of columns:

- Service columns:
  - Source system ID is a unique identifier. it's a required column for scd2_plus - **unique_key**
  - Source System UpdatedDate reflects a date when the corresponding entity was created or updated in the source system. It's a required column for scd2_plus - **updated_at**
  - Staging LoadDate is the date when the record was added into Staging area. It's added to demo the out of order records (backdated transactions issue) and emulate incremental load in scd2. It's nice to have for scd2_load (**loaded_at**). The column is used in the de-duplication to prioritize the latest coming data with the same ID and UpdatedDate, but possible different meaningful columns. Without Staging LoadDate, the outcome is unpredictable in the case of duplicates. One, random, record will be selected.
  - Comment is a text to describe expected load into scd2
- The columns where a change means fixing an issue. No need to create a new record in scd2. They should be always the same in all versions of the same entity. They are candidates for **punch_thru_cols**
  - Name
  - BirthdayDate
- A descriptive column to tell something about the changes in an entity, not significant enough to create a new row. It's **update_cols**
- And the rest of the columns should create a new row in scd2 when there is a change. They are **check_at**.
  - Label
  - Amount

Out of order records are highlighted in red. The records have more recent Source System UpdatedDate than already existing versions of the same entities. They may be added into Staging with a delay for whatever reason or, even, the update itself should have been happened earlier in Source System, but did not.


![img](images/StagingData.png)

**_Backdated transactions (out of order records) Insurance Industry example_**: Your Auto policy due to renewal on Jan 15. An insurance transaction system automatically creates a renewal transaction 2 months ahead, mid-November (Futuredated transaction - issued in Nov 15, but effective Jan 15). You buy a new car on Dec 12 and add the new car to your Auto policy immediately. The system creates a new transaction for your current Auto policy (Normal transaction - issued on Dec 12 and effective Dec 12) and a transaction for the renewal policy (issued in Dec 12, after the 1st one issued on Nov 15 and effective the same, Jan 15).

10 days later you notify the insurer, your teen son drives now your old car since Dec 12. The system creates a new transaction for your current Auto policy (Backdated transaction - issued on Dec 22 and effective Dec 12) and a transaction for the renewal policy (issued on Dec 22, after the 2nd one issued on Dec 12 and effective Jan 15).

You will pay more for your old car coverage since Dec 12 because the teen-driver starts driving the car on Dec 12, not Dec 22 when you notified your insurer.

Driver Birthday Date is an attribute of DIM_DRIVER scd2 and transactions reflecting increase in the premium should correspond to a proper risk attribute (Driver age) value. **Effective Date** is used as **update_cols**. It does not matter when the transaction was added in the system, only when the risk increased is important. Birthday Date is **check_cols** in this scenario, because if there is an error, not just the attribute should be fixed, but also a new transaction should be issued to adjust the premium.

### Fully customized scd2_plus dimension


![img](images/scd2_plus_full_config.png)

Both loads (one time (batch) and incremental) produces the same target table data because **loaded_at** is configured.  Only loaded_at and updated_at are different.

### Minimum configuration of scd2_plus dimension

In a case when **loaded_at** is not added in the configuration, only incremental load produces the expected result.


![img](images/scd2_plus_min_config_incremental_load.png)

One time (batch) load cannot order duplicated records properly without **loaded_at**. Wrong values highlighted in red.


![img](images/scd2_plus_min_config_one_time_load.png)

## SCD2 Utility and Maintenance Macros

### collapse_consecutive_scd_hash

The **collapse_consecutive_scd_hash** macro fixes consecutive SCD2 versions with the same **scd_hash**.

Consecutive versions with the same **scd_hash** represent the same values in **check_cols** and can be joined into a single SCD2 version.

The macro preserves the beginning of the first version and the end of the last version in the consecutive group and recalculates the record version numbers.

Example:

```bash
dbt run-operation collapse_consecutive_scd_hash \
  --args '{
    model_name: dim_scd2_plus_full_config,
    unique_key: id,
    scd_valid_from_col_name: valid_from_dt,
    scd_valid_to_col_name: valid_to_dt,
    scd_record_version_col_name: version
  }'
```

Use **no_consecutive_duplicate_scd_hash** to identify this condition and to validate the table after the cleanup.

### print_scd_hash

The **print_scd_hash** macro prints **check_cols** and the SQL expression used to calculate **scd_hash** for an SCD2 model.

Example:

```bash
dbt run-operation print_scd_hash \
  --args '{model_name: dim_scd2_plus_full_config}'
```

This macro is useful for troubleshooting **scd_hash** differences and when a column is added to or removed from **check_cols**.

It can also be used to get the hash expression required to recalculate historical **scd_hash** values after a change in **check_cols** configuration.

### is_scd2_update_run

**is_scd2_update_run()** is similar to dbt **is_incremental()**, but is intended for models materialized with **scd2_plus**.

It can be used when part of the model SQL should run only when an existing SCD2 table is being updated and not during the initial table creation.

Example:

```sql
{% if dbt_scd2_plus.is_scd2_update_run() %}

    -- SQL executed only when an existing SCD2 table is updated

{% endif %}
```

## Design Recommendations

### Intermediate model

When **scd2_current_matches_source** is used, create an intermediate model containing all source transformations required by the SCD2 model.

The same intermediate model should be used as:

- the source for the SCD2 model;
- **source_model** for the **scd2_current_matches_source** test.

An **ephemeral** intermediate model can be used so an additional physical database object is not required.

Example intermediate model:

```sql
{{ config(materialized='ephemeral') }}

select
    id,
    label,
    amount,
    SourceSystem_UpdatedDate
from {{ source('dwh', 'scd2_plus_staging_data') }}
```

The SCD2 model then references the intermediate model:

```sql
select *
from {{ ref('int_scd2_plus_full_config_incremental_load') }}
```

Using the same transformed data in the SCD2 model and the test guarantees that **scd_hash** is calculated from exactly the same values.

An intermediate model is not required if **scd2_current_matches_source** is not used.

See [SCD2 Design Recommendations](README_SCD2_DESIGN_RECOMMENDATION.md) for additional recommendations about values used in **check_cols**, numeric precision, Boolean columns and model configuration.


## What if there are new columns or existing should be re-configured or dropped?

If your SCD2 model logic has changed, the transformations on your new rows of data may diverge from the historical transformations, which are stored in your target table.

The new columns must be added manually to the target tables.

The not-needed columns present in SELECT and not mentioned in **check_cols, punch_thru_cols or update_cols** do not impact the target table. If they are already in the target table, they must be dropped manually before the next run.

A new column in **check_cols** changes the definition of **scd_hash**.

When **check_cols** configuration changes for an existing SCD2 table, historical **scd_hash** values may need to be recalculated before the modified model is run. Otherwise, the change in the hash definition itself may create unnecessary new SCD2 versions.

Use the **print_scd_hash** macro to print the hash expression generated from the current **check_cols** configuration:

```bash
dbt run-operation print_scd_hash \
  --args '{model_name: your_scd2_model}'
```

See [Adding a New Column to an SCD2 Model](ADDING_NEW_COLUMN_SCD2_MODEL.md) and [Removing Column from an SCD2 Model](REMOVING_COLUMN_SCD2_MODEL.md) for recommendations about adding, removing or reconfiguring columns in an existing SCD2 model.

A new column in **punch_thru_cols or update_cols** will work as described above. Nothing special.

