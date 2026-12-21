#!/bin/bash

# Utils functions for application.sh

#####################
# Build a STAC / DEDL catalog id for application output, when defined for the app.
#
# INPUTS
# ======
#   $1  - app (any case, e.g. ENERGY_INDICATORS)
#   $2  - ini_year
#   $3  - ini_month
#   $4  - end_day
#   $5  - request_model
#   $6  - request_experiment
#   $7  - request_generation
#   $8  - request_realization
#   $9  - request_activity
#   $10 - request_resolution
#####################
function get_stac_structure() {
    local app="${1^^}"
    local ini_year="$2"
    local ini_month="$3"
    local end_day="$4"
    local request_model="$5"
    local request_experiment="$6"
    local request_generation="$7"
    local request_realization="$8"
    local request_activity="$9"
    local request_resolution="${10}"

    # Output for apps other than energy indicators have to be confirmed with their devs.
    if [[ "${app}" == "ENERGY_INDICATORS" ]]; then
        echo "EO.BSC.DAT.${app}/data/${ini_year}/${ini_month}/EO.BSC.DAT.${app}_${ini_year}${ini_month}01T000000_${ini_year}${ini_month}${end_day}T230000__${request_model}__${request_experiment}__${request_generation}__${request_realization}__${request_activity}__${request_resolution}"
    elif [[ "${app}" == "HYDROLAND" ]]; then
        echo ""
    #    echo "EO.UFZ.DAT.${app}/data/${ini_year}/${ini_month}/EO.BSC.DAT.${app}_${ini_year}${ini_month}01T000000_${ini_year}${ini_month}${end_day}T230000__${request_model}__${request_experiment}__${request_generation}__${request_realization}__${request_activity}__${request_resolution}"
    elif [[ "${app}" == "HYDROMET" ]]; then
        echo ""
    #    echo "EO.DWD.DAT.${app}/data/${ini_year}/${ini_month}/EO.BSC.DAT.${app}_${ini_year}${ini_month}01T000000_${ini_year}${ini_month}${end_day}T230000__${request_model}__${request_experiment}__${request_generation}__${request_realization}__${request_activity}__${request_resolution}"
    elif [[ "${app}" == "WILDFIRES_WISE" ]]; then
        echo ""
    #    echo "EO.FMI.DAT.${app}/data/${ini_year}/${ini_month}/EO.BSC.DAT.${app}_${ini_year}${ini_month}01T000000_${ini_year}${ini_month}${end_day}T230000__${request_model}__${request_experiment}__${request_generation}__${request_realization}__${request_activity}__${request_resolution}"
    elif [[ "${app}" == "WILDFIRES_FWI" ]]; then
        echo ""
    #    echo "EO.FMI.DAT.${app}/data/${ini_year}/${ini_month}/EO.BSC.DAT.${app}_${ini_year}${ini_month}01T000000_${ini_year}${ini_month}${end_day}T230000__${request_model}__${request_experiment}__${request_generation}__${request_realization}__${request_activity}__${request_resolution}"
    # Francesc: I think obsall does not produce anthing to be public on the DESP.
    else
        echo ""
    fi
}
