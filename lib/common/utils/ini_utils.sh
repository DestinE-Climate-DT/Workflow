#!/bin/bash
# Utils functions for ini.sh

#####################################################
# Deletes IFS rundir in the INI step for a clean run
# Globals:
#    HPCROOTDIR
# Arguments:
#
#####################################################
function rm_rundir_ifs() {
    rm -rf "$HPCROOTDIR"/rundir
}

#####################################################
# Deletes ICON rundir in the INI step for a clean run
# Globals:
# Arguments:
#
#####################################################
function rm_rundir_icon() {
    true
}

###############################################
# If requested, perturb temperature field in
# IFS using the member number as seed.
# The first member (fc0) is the control one
# so it is not perturbed.
###############################################
function perturb_ifs() {
    # TO test and revise
    if [ "${OCE_ini_member_perturb}" = "true" ]; then

        ## standard deviation in gaussian normal distribution
        DEFAULT_PERTURBATION=0.0002

        ## realization starts at 1
        # lib/common/util.sh (get_member_number) (auto generated comment)
        MEMBER_NUMBER=$(get_member_number "${MEMBER_LIST}" ${MEMBER})

        RESTART_IN=${INIPATH}/${SIM_START_DATE}/${MEMBER}/${OCEAN_MODEL}/V40/${OCEAN_GRID}/${SIM_START_DATE}/restart.nc

        ADDITIONAL_BINDINGS=("$RESTART_IN")
        # lib/common/util.sh (setup_additional_binds) (auto generated comment)
        bindings=$(setup_additional_binds ${ADDITIONAL_BINDINGS})

        # lib/LUMI/config.sh (load_singularity) (auto generated comment)
        # lib/MARENOSTRUM5/config.sh (load_singularity) (auto generated comment)
        load_singularity
        # TO-DO: copy container to LUMI!
        singularity exec \
            --env "RESTART_IN=${RESTART_IN}" \
            --env "MEMBER_NUMBER=${MEMBER_NUMBER}" \
            --env "DEFAULT_PERTURBATION=${DEFAULT_PERTURBATION}" \
            ${bindings} \
            ${CONTAINER_DIR}/ensembles/ensembles_${ENSEMBLES_VERSION}.sif \
            python3 ${SCRIPTDIR}/ensembles/perturb_nemo_restart.py -f $RESTART_IN -r $MEMBER_NUMBER -p $DEFAULT_PERTURBATION

        ## unlink unperturbed and link perturbed restart file
        unlink $RESTART_IN
        ln -s ${RESTART_IN%.*}_${MEMBER_NUMBER}_$DEFAULT_PERTURBATION.nc $RESTART_IN

    fi
}

function perturb_icon() {
    true
}

function perturb_nemo() {
    true
}

function copy_restarts_from_expid() {
    # For a restarted run, copy restarts from the source experiment's latest chunk
    # to the target restart directory of the new experiment.
    # The 'current' symlink in RESTARTS_FROM_PATH points to the latest completed chunk.
    # Arguments:
    #   $1  RESTART_DIR  destination directory: the chunk-1 dir (${PRE_RESTART_DIR}/1/,
    #       the default) or, for IFS-FESOM, the dated dir of SIM_START_DATE.
    RESTART_DIR=${1:-${PRE_RESTART_DIR}/1/}

    if [ -d ${RESTARTS_FROM_PATH} ]; then
        mkdir -p ${RESTART_DIR}
        # Use rsync with -L to follow symlinks (resolves 'current' to actual chunk directory)
        # Copy all files and directories from the source experiment's final chunk, excluding backups
        # Also exclude stale restart leftovers from previous chunks (pattern: name_<runlength>_<jobid>)
        # which accumulate in old-workflow experiments that use a flat 'current' directory
        SRC_RESTART_DIR="${RESTARTS_FROM_PATH%/}"
        find -L "${SRC_RESTART_DIR}" -type f \
            ! -name '*-backup' \
            ! -name 'fesom_raw_restart_*' \
            ! -name 'rcf_*' \
            ! -name 'waminfo_*' |
            xargs -P 16 -I{} bash -c "
                rel=\"\${1#\$2/}\"
                dest=\"\$3/\$(dirname \"\$rel\")\"
                mkdir -p \"\$dest\"
                rsync -aL --inplace --info=progress2 \"\$1\" \"\$dest/\"
            " _ {} "${SRC_RESTART_DIR}" "${RESTART_DIR}"
        # Verify that files were copied
        if [ "$(ls -A ${RESTART_DIR})" ]; then
            echo "Restart files copied successfully from ${RESTARTS_FROM_PATH} to ${RESTART_DIR}"
        else
            echo "No restart files found in ${RESTARTS_FROM_PATH}"
            exit 1
        fi
    else
        echo "The given RESTART_FROM ${RESTART_FROM} does not contain the requested restarts files, or the given RESTARTS_FROM_PATH ${RESTARTS_FROM_PATH} does not exist"
        exit 1
    fi

    # Modify nemorcf file to point to the new location (IFS-NEMO specific)
    # FESOM does not have this file, so the modification is skipped if not present
    if [ -f "${RESTART_DIR}/nemorcf" ]; then
        sed -i "s#${RESTARTS_FROM_PATH}#${RESTART_DIR}#" "${RESTART_DIR}/nemorcf"
    fi
}

#####################################################
# IFS-FESOM: copies RESTARTS_FROM_PATH into the dated
# dir of SIM_START_DATE, which chunk 1 restarts from.
# Globals:
#    RESTARTS_FROM_PATH, PRE_RESTART_DIR, SIM_START_DATE
#####################################################
function copy_restarts_from_expid_fesom() {
    local dst_dir
    # lib/common/util.sh (get_raps_restart_name) (auto generated comment)
    dst_dir="${PRE_RESTART_DIR}/$(get_raps_restart_name "${SIM_START_DATE}")"
    # lib/common/utils/ini_utils.sh (copy_restarts_from_expid) (auto generated comment)
    copy_restarts_from_expid "${dst_dir}/"

    # Older layouts keep fesom.clock inside fesom_raw_restart; RAPS reads it from the top
    if [ ! -f "${dst_dir}/fesom.clock" ] && [ -f "${dst_dir}/fesom_raw_restart/fesom.clock" ]; then
        cp "${dst_dir}/fesom_raw_restart/fesom.clock" "${dst_dir}/fesom.clock"
    fi
}
