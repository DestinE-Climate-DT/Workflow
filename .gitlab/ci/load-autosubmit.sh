# shellcheck shell=bash
# Shared loader for Autosubmit on the Jacamar runner.  Sourced -- do not
# execute -- so the module changes persist in the caller's shell.
#
# Callers: .gitlab/ci/jacamar-smoke.yml `identity-env-check`,
# .gitlab/ci/jacamar-tsuite.yml `.tsuite-defaults` (parent-side),
# and wftools/tsuite_pipeline/templates/before_script.sh (child pipeline).
#
# Loads autosubmit/$AUTOSUBMIT_VERSION (e.g. 4.1.17; empty -> default module)
# and exports AS_VERSION, the version the binary reports.

# Jacamar sanitises the environment -- re-add site module trees.
module use /appl/AS/modules

as_ver=${AUTOSUBMIT_VERSION#autosubmit}
as_module=autosubmit${as_ver:+/${as_ver#/}}
if ! module load "$as_module"; then
    echo "ERROR: Failed to load module $as_module"
    module avail autosubmit
    return 1
fi
AS_VERSION=$(autosubmit --version 2>/dev/null | tail -n 1)
export AS_VERSION
echo "Autosubmit: $AS_VERSION ($(command -v autosubmit))"
