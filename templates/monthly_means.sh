#!/bin/bash

set -xuve

# HEADER

HPCROOTDIR=${1:-%HPCROOTDIR%}
CURRENT_ARCH=${2:-%CURRENT_ARCH%}
LIBDIR=${3:-%CONFIGURATION.LIBDIR%}
SCRIPTDIR=${4:-%CONFIGURATION.SCRIPTDIR%}
FDB_HOME=${5:-%REQUEST.FDB_HOME%}
HPC_CONTAINER_DIR=${6:-%CURRENT_CONTAINER_DIR%}
GSV_VERSION=${7:-%GSV.VERSION%}
CLASS=${8:-%REQUEST.CLASS%}
DATASET=${9:-%REQUEST.DATASET%}
ACTIVITY=${10:-%REQUEST.ACTIVITY%}
EXPERIMENT=${11:-%REQUEST.EXPERIMENT%}
GENERATION=${12:-%REQUEST.GENERATION%}
MODEL=${13:-%REQUEST.MODEL%}
EXPVER=${14:-%REQUEST.EXPVER%}
MEMBER=${15:-%MEMBER%}
MEMBER_LIST=${16:-%EXPERIMENT.MEMBERS%}
SPLIT_START_DATE=${17:-%SPLIT_START_DATE%}
SPLIT_END_DATE=${18:-%SPLIT_END_DATE%}
SCRATCH_DIR=${19:-%CURRENT_SCRATCH_DIR%}
HPC_PROJECT_ROOT=${20:-%CURRENT_HPC_PROJECT_ROOT%}
LOCAL_DIR=${21:-%CURRENT_LOCAL_DIR%}

# END_HEADER

# NRT: recompute the month's monthly means (clmn) on its last daily split.
# Not wired into any job yet; DQC_BASIC runs the same function meanwhile.

HPC=$(echo "${CURRENT_ARCH}" | cut -d- -f1)
. "${LIBDIR}"/common/util.sh
. "${LIBDIR}"/"${HPC}"/config.sh

# lib/common/util.sh (get_member_number) (auto generated comment)
REALIZATION=$(get_member_number "${MEMBER_LIST}" "${MEMBER}")

# lib/common/util.sh (run_monthly_means) (auto generated comment)
run_monthly_means "${SPLIT_START_DATE}" "${SPLIT_END_DATE}"
