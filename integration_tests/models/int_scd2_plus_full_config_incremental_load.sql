{{ config(materialized='ephemeral') }}

select 
id,
name,
label,
amount,
birthdayDate,
description,
SourceSystem_UpdatedDate,
Staging_LoadDate
from {{ source('dwh','scd2_plus_staging_data') }}
where Staging_LoadDate='{{  var('loaddate') }}'/*to emulate ongoing load */
