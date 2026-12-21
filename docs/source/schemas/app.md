### App

Schema for the app section of the workflow

| Property | Type | Required | Possible Values | Deprecated | Default | Description |
| -------- | ---- | -------- | --------------- | ---------- | ------- | ----------- |
| OUTPATH | `string` | ✅ | string|  |  | Path to the output directory |
| ENERGY_INDICATORS | `string` |  | `False` `True`|  |  | If energy indicators enabled |
| ENERGY_INDICATORS_WRAPPER | `string` |  | `False` `True`|  |  | If the energy indicators wrapper is enabled |
| ENERGY_INDICATORS_CLEAN_OPA | `string` |  | `False` `True`|  |  | If the ENERGY_INDICATORS_CLEAN_OPA job is enabled |
| HYDROLAND | `string` |  | `False` `True`|  |  | If hydroland enabled |
| HYDROLAND_WRAPPER | `string` |  | `False` `True`|  |  | If the hydroland wrapper is enabled |
| HYDROLAND_CLEAN_OPA | `string` |  | `False` `True`|  |  | If the HYDROLAND_CLEAN_OPA job is enabled |
| HYDROMET | `string` |  | `False` `True`|  |  | If hydromet enabled |
| HYDROMET_WRAPPER | `string` |  | `False` `True`|  |  | If the hydromet wrapper is enabled |
| HYDROMET_CLEAN_OPA | `string` |  | `False` `True`|  |  | If the HYDROMET_CLEAN_OPA job is enabled |
| WILDFIRES_FWI | `string` |  | `False` `True`|  |  | If wildfires FWI enabled |
| WILDFIRES_FWI_WRAPPER | `string` |  | `False` `True`|  |  | If the wildfires FWI wrapper is enabled |
| WILDFIRES_FWI_CLEAN_OPA | `string` |  | `False` `True`|  |  | If the WILDFIRES_FWI_CLEAN_OPA job is enabled |
| WILDFIRES_WISE | `string` |  | `False` `True`|  |  | If wildfires WISE enabled |
| WILDFIRES_WISE_WRAPPER | `string` |  | `False` `True`|  |  | If the wildfires WISE wrapper is enabled |
| WILDFIRES_WISE_CLEAN_OPA | `string` |  | `False` `True`|  |  | If the WILDFIRES_WISE_CLEAN_OPA job is enabled |
| OBSALL | `string` |  | `False` `True`|  |  | If OBSALL enabled |
| OBSALL_WRAPPER | `string` |  | `False` `True`|  |  | If the OBSALL wrapper is enabled |
| OBSALL_CLEAN_OPA | `string` |  | `False` `True`|  |  | If the OBSALL_CLEAN_OPA job is enabled |
| DATA | `string` |  | `False` `True`|  |  | If data workflow enabled |
| DATA_WRAPPER | `string` |  | `False` `True`|  |  | If the data wrapper is enabled |
| READ_FROM_DATABRIDGE | `string` |  | `False` `True`|  |  | If the data will be read from the databridge |
