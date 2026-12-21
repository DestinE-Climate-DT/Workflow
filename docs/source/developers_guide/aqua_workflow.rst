.. _aqua-workflow:
AQUA analysis workflow
======================

This section describes how the AQUA analysis workflow is integrated into the Climate DT Workflow.
It focuses on the four main job templates and their configuration:

- ``templates/remote_setup/aqua_setup.sh`` (AQUA installation and catalog setup)
- ``templates/aqua/lra_generator.sh`` (LRA generation)
- ``templates/aqua/aqua_analysis.sh`` (AQUA analysis)
- ``templates/aqua/aqua_push.sh`` (publishing and catalog updates)

There are also these additional jobs that can be enabled optionally:

- ``templates/aqua/grid_build.sh`` (build matching grids for AQUA)
- ``templates/aqua/sync_lra.sh`` (sync LRA data to LUMI)
- ``templates/aqua/update_catalog.sh`` (Updates the catalog urlpath with the new LRA location in LUMI)

.. _overview-aqua:
Overview
--------

The AQUA pipeline is an **optional additional workflow** that can be attached to model simulations by setting ``CONFIGURATION.ADDITIONAL_JOBS.AQUA`` to ``True``.

It has two modes of operation. The first one is the most common and is used to perform the complete AQUA analysis from climatic simulations. To use this mode, the variable ``CONFIGURATION.ADDITIONAL_JOBS.LRA`` must be set to ``True``. When enabled, it:

- Installs AQUA and sets up the catalog structure on the HPC system.
- Generates a Low Resolution Archive (LRA) view for AQUA.
- Runs AQUA analysis inside a Singularity container.
- Publishes plots and catalog entries to external services (AQUA web and ClimateDT Catalog).

The second mode is used to run AQUA analysis on a previous experiment that has already had the LRA executed. In this case, the variable ``AQUA.PREV_EXP`` must contain a valid experiment ID. The workflow skips the LRA generation step and runs AQUA analysis on the indicated previous experiment.

This page provides a conceptual overview of these steps and how they are wired through the workflow configuration.

Additionally, you can configure the following optional features:

- Setting ``CONFIGURATION.ADDITIONAL_JOBS.SYNC_LRA`` to ``True`` will trigger the synchronization of LRA data to LUMI.
- Setting ``CONFIGURATION.ADDITIONAL_JOBS.AQUA_GRID_BUILD`` to ``True`` will trigger the execution of the ``AQUA_GRID_BUILD`` job after the first simulation chunk is completed. This job builds the matching grids for AQUA analysis.

The following diagram illustrates the workflow steps and their dependencies, omitting some details for clarity. It uses the ``model`` workflow with the ``LRA`` job and the optional ``SYNC_LRA`` and ``AQUA_GRID_BUILD`` steps. This example shows a 2-year simulation (24 chunks) of the IFS-NEMO model with a single member and is compatible with the MN5 platform.

.. mermaid:: ../mermaid_diagrams/aqua_sim.mmd

To reproduce this workflow using the ClimateDT Workflow, you can set the following configuration variables in your experiment configuration file ``conf/main.yml``:

..  code-block:: yaml

  RUN:
    WORKFLOW: model
    ENVIRONMENT: intel
    PROCESSOR_UNIT: cpu
    TYPE: research
  MODEL:
    NAME: ifs-nemo
    SIMULATION: test-ifs-nemo
    GRID_ATM: tco79l137
    GRID_OCE: eORCA1_Z75
    INPUTS: '%HPCROOTDIR%/%PROJECT.PROJECT_DESTINATION%/dvc-cache-de340'
    DVC_INPUTS_BRANCH: experiment/control-100y-1990-debug-configuration
  EXPERIMENT:
    DATELIST: 19900101
    MEMBERS: fc0
    CHUNKSIZEUNIT: month
    CHUNKSIZE: 1
    NUMCHUNKS: 24
    CALENDAR: standard
  REQUEST:
    ACTIVITY: baseline
    EXPERIMENT: cont
    GENERATION: 2
  CONFIGURATION:
    DATA_PORTFOLIO: full
    RAPS_EXPERIMENT: control
    RAPS_USER_FLAGS: --inproot-namelists
    ADDITIONAL_JOBS:
      TRANSFER: 'False'
      BACKUP: 'False'
      WIPE: 'False'
      DQC: 'True'
      CLEAN: 'True'
      AQUA: 'True'
      MEMORY_CHECKER: 'True'
      SYNC_LRA: 'True'
      LRA: 'True'
      AQUA_GRID_BUILD: 'True'
  AQUA:
    DRIVER: netcdf


Main AQUA Workflow steps
--------------

In this section we describe the main workflow steps that are executed when the AQUA workflow is enabled. The variables used in these steps are defined in the files ``conf/additional_jobs/aqua-True.yml`` and ``conf/additional_jobs/aqua_lra_generator-True.yml``, and are described in the section :ref:`variable-mapping-aqua`.

AQUA_SETUP (``aqua_setup.sh``)
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The **AQUA_SETUP** job installs AQUA and prepares the catalog structure on the HPC system:

- **Purpose**: installs AQUA in the configured directory and sets up the experiment catalog entry before any AQUA-related computation can proceed.
- **Template**: ``templates/remote_setup/aqua_setup.sh``.
- **Platform**: runs on the ``<HPCARCH>-login`` platform, which is the login node of the used HPC system.
- **Container**: uses the AQUA Singularity image (``aqua-diagnostics_${AQUA.CONTAINER_VERSION}.sif``).
- **Run type**: this is a job that executes once per start date. If the workflow runs with multiple start dates, this step runs once for each start date.
- **Key actions**:

  - Fills the yaml template corresponding to the AQUA configuration with the experiment and model information, and writes it to ``config_catalog_${START_DATE}_AQUA_SETUP``. For further details, please see the section :ref:`variable-mapping-aqua`.
  - Loads the platform configuration and required utilities.
  - Unpacks the AQUA catalog repository synced in the REMOTE_SETUP.
  - Executes the ``install_aqua`` helper, which:

    - Backs up any existing AQUA installation directory by renaming it with a timestamp suffix.
    - Fills in the catalog config with the simulation start date when ``AQUA.START_DATE`` is not provided.
    - Installs AQUA using ``aqua install ${HPCARCH_short} -p "${AQUA_CONFIG}"``.
    - Adds the working catalog (``aqua add "${CATALOG_NAME}" -e ...``) if it does not already exist, and adds the observation catalog (``aqua add obs -e ...``) if needed.
    - Optionally updates the AQUA machine and matching-grid YAML files when ``CONFIGURATION.ADDITIONAL_JOBS.AQUA_GRID_BUILD`` is enabled.
    - Generates the experiment catalog entry with ``aqua catgen`` when the catalog file is missing, or when ``AQUA.REGENERATE_CATALOGS`` is set to ``true``. In the latter case, the existing catalog file is removed first.
    - The catalog generation uses the data portfolio configuration and the generated catalog config file (``config_catalog_${START_DATE}_AQUA_SETUP``).


This step must complete successfully before any other AQUA jobs can run, as it establishes the AQUA environment and catalog structure.

LRA_GENERATOR (``lra_generator.sh``)
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The **LRA_GENERATOR** job uses the tool `AQUA DROP <https://aqua.readthedocs.io/en/latest/drop.html>`__ (Data Reduction OPerator) to perform data reduction on the simulation output and create a low-resolution archive (LRA) for AQUA analysis. The specific variables for this step are defined in the file ``conf/additional_jobs/aqua_lra_generator-True.yml``.

- **Purpose**: Generates the LRA files for AQUA analysis of the current experiment simulations.
- **Template**: ``templates/aqua/lra_generator.sh``.
- **Platform**: runs on the default HPC partition (``<HPCARCH>``).
- **Container**: uses the AQUA Singularity image (``aqua-diagnostics_${AQUA.CONTAINER_VERSION}.sif``).
- **Run type**: this job runs once per simulation chunk. This job depends on the simulation jobs and basic quality control (``SIM``, ``DQC_BASIC``) as well as ``AQUA_SETUP``. It also waits for the ``LRA_GENERATOR`` job of the preceding chunk to complete before it can start to prevent incomplete analysis data.
- **Key actions** :

  - Fills the yaml template with AQUA configuration for the LRA job, and writes it to ``config_catalog_${JOBNAME}``, where `JOBNAME` is an internal variable generated by Autosubmit that identifies the job. For further details, please see the section :ref:`variable-mapping-aqua`.
  - Loads the platform configuration and required utilities.
  - Resolves the ensemble **realization** from the member list using ``get_member_number``.
  - Calls the AQUA CLI within a singularity container to:

    - Select the catalog (``aqua set ${CATALOG_NAME}``).
    - Generate the LRA data for the current chunk.

      ``aqua drop -c $ONLY_LRA_PATH -d --realization r$REALIZATION --driver $DRIVER --startdate ... --enddate ...``.


AQUA_ANALYSIS (``aqua_analysis.sh``)
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The **AQUA_ANALYSIS** job runs the diagnostics inside the AQUA container and verifies that plots are produced:

- **Purpose**: executes AQUA diagnostics on the LRA data and writes plots and outputs to ``${APP.OUTPATH}/aqua-analysis``.
- **Template**: ``templates/aqua/aqua_analysis.sh``.
- **Platform**: runs on the default HPC partition (``<HPCARCH>``).
- **Container**: uses the AQUA Singularity image (``aqua-diagnostics_${AQUA.CONTAINER_VERSION}.sif``).
- **Run type**: this job runs every ``JOBS.AQUA_ANALYSIS.FREQUENCY`` chunks (by default every 12 chunks). It depends on the completion of the ``LRA_GENERATOR`` job for the current chunk. It also waits for the previous ``AQUA_ANALYSIS`` job to complete before it can start to prevent incomplete analysis data.
- **Key actions**:

  - Loads platform configuration and required utilities.
  - If ``CONFIGURATION.ADDITIONAL_JOBS.LRA`` is ``True``, it uses the LRA generated in the previous step; otherwise, it uses the LRA from a previous experiment (``AQUA.PREV_EXP``).
  - Builds **additional bind mounts** (project scratch, operational scratch, project/data directories).
  - Resolves the ensemble **realization** with ``get_member_number``.
  - Executes the AQUA CLI within a singularity container:

  ``aqua analysis --loglevel debug --model $MODEL_AND_RES --exp $EXPERIMENT_NAME --source $SOURCE --outputdir $OUTPATH --catalog $CATALOG --realization r$REALIZATION --config $AQUA_ANALYSIS_CONFIG --kind $ANALYSIS_KIND``.

  - **Post-check**

    - Searches for recently modified ``*.pdf`` files under ``${OUTPATH}/${CATALOG}/${MODEL_AND_RES}/${EXPERIMENT_NAME}/r${REALIZATION}``. Files are considered recent if they have been modified within the last ``AQUA.SEARCH_TIME`` minutes.
    - Fails the job if no recent plots are found.


AQUA_PUSH (``aqua_push.sh``)
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The **AQUA_PUSH** job moves the analysis results from the HPC system to local and remote targets and updates the public catalog:

- **Purpose**: collect plots and catalog entries from the HPC, then publish them to:

  - AQUA web (figures),
  - ClimateDT Catalog (catalog entries and keys).

- **Template**: ``templates/aqua/aqua_push.sh``.
- **Platform**: runs on ``local`` (typically Autosubmit VM).
- **Run type**: this job runs with the same frequency as the ``AQUA_ANALYSIS`` job (by default every 12 chunks). It waits for the job ``AQUA_ANALYSIS`` to complete before it can start.
- **Key components**

  - Syncs directories containing the updated AQUA catalog and the AQUA figures from the HPC login node to the local platform.
  - Identifies the **realization** using ``get_member_number``.
  - Defines ``indir`` and ``exps`` pointing to the local analysis directory and experiment path.
  - If ``CONFIGURATION.ADDITIONAL_JOBS.LRA`` is ``True``, it uses the current experiment produced data for the push; otherwise, it uses the previous experiment specified by ``AQUA.PREV_EXP``.

  - **Push figures to AQUA web** (``push_figures``):


    - Runs a Singularity container with environment variables for ``BUCKET``, ``REPOSITORY``, ``indir``, ``exps``, ``AWS_PROFILE`` and ``GROUPING_CONFIG``.
    - Binds ``SSH_AUTH_SOCK`` and the input directory.
    - Calls ``aqua-web/push_analysis.sh --config ${GROUPING_CONFIG} --format pdf,png,svg --bucket ${BUCKET} --repository ${REPOSITORY} --no-update ${indir} ${exps}``.

  - **Update ClimateDT Catalog** (``push_updated_catalog``):

    - Enters the target catalog directory and:

      - Ensures the target branch exists (one branch per experiment, ``branch=${EXP}``).
      - Commits any catalog changes related to the AQUA run.
      - Merges with the remote branch (using a merge strategy that prefers local changes).
      - Pushes only when there are new local commits.

  - Feature toggles.

    - ``PUSH_FIGURES``: controls whether ``push_figures`` is executed. It can be activated explicitly by setting ``CONFIGURATION.ADDITIONAL_JOBS.AQUA_PUSH.PUSH_FIGURES`` to ``True``. It is set to ``True`` by default unless SYNC_LRA is enabled, in which case it is set to ``False``.
    - ``PUSH_CATALOG``: controls whether ``push_updated_catalog`` is executed. It can be activated explicitly by setting ``CONFIGURATION.ADDITIONAL_JOBS.AQUA_PUSH.PUSH_CATALOG`` to ``True``. It is set to ``True`` by default.

Sync-LRA AQUA Workflow steps
--------------

This section describes the additional workflow steps that are executed when the LRA synchronization to LUMI is enabled. This is done by setting ``CONFIGURATION.ADDITIONAL_JOBS.SYNC_LRA`` to ``True``. The variables used in these steps are defined in the file ``conf/additional_jobs/sync_lra-True.yml`` and are described in the section :ref:`variable-mapping-aqua`.

SYNC_LRA (``sync_lra.sh``)
~~~~~~~~~~~~~~~~~~~~~~~~~

The **SYNC_LRA** job copies the generated LRA files from the HPC filesystem to a central location on LUMI which is defined by the variable ``AQUA.CENTRAL_LRA_OUTPUT_PATH``:

- **Purpose**: export the LRA data produced by the AQUA workflow to the central LUMI directory.
- **Template**: ``templates/aqua/sync_lra.sh``.
- **Platform**: runs on ``lumi-login``.
- **Run type**: this job runs once per workflow execution. This job depends on all the ``LRA_GENERATOR`` and ``AQUA_ANALYSIS`` jobs to be completed before it can start.
- **Key actions**:

  - Builds the target path from the catalog name, model name, resolution and experiment name.
  - Uses ``rsync`` to copy the LRA directory from the HPC host to the LUMI path.

UPDATE_CATALOG (``update_catalog.sh``)
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The **UPDATE_CATALOG** job rewrites the generated AQUA catalog entry so that it points to the LRA central location on LUMI:

- **Purpose**: update the catalog YAML to reference the central LUMI LRA path instead of the local HPC output path.
- **Template**: ``templates/aqua/update_catalog.sh``.
- **Platform**: runs on ``%DEFAULT.HPCARCH%``.
- **Run type**: this job runs once per member. Runs after ``SYNC_LRA`` has completed.
- **Key actions**:

  - Replaces the local LRA output path with the centralized LRA output path using ``sed -i``.
  - Ensures that the catalog entry now points to the synchronized LRA location.

PUSH_UPDATED_CATALOG (``aqua_push.sh``)
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The **PUSH_UPDATED_CATALOG** job publishes the updated catalog entries after the LRA synchronization and catalog path update have completed:

- **Purpose**: push the updated catalog changes to the ClimateDT Catalog repository.
- **Template**: ``templates/aqua/aqua_push.sh``.
- **Platform**: runs on ``local``.
- **Run type**: this job runs once per member. Runs after ``UPDATE_CATALOG`` has completed.
- **Key actions**:

  - Reuses the same push logic as the main AQUA push job, but with figure publishing disabled and catalog publishing enabled (``PUSH_FIGURES=false`` and ``PUSH_CATALOG=true``).
  - Syncs the updated catalog tree from the HPC to the local platform.
  - Runs the catalog update logic to commit and push the catalog changes to the remote repository. The only change done is updating path of the LRA data from the HPC to the central location on LUMI.

Build AQUA grid workflow steps
--------------

This section describes the additional workflow step that is executed when the AQUA grids build is enabled. This is done by setting ``CONFIGURATION.ADDITIONAL_JOBS.AQUA_GRID_BUILD`` to ``True``. It runs after the first simulation chunk has completed to extract native grid structures and create grid definition files for AQUA/LRA_GENERATOR. It only contains one job. The variables used in this step are defined in the file ``conf/additional_jobs/aqua_grid_build-True.yml`` and are described in the section :ref:`variable-mapping-aqua`.

AQUA_GRID_BUILD (``grid_build.sh``)
~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~

The **AQUA_GRID_BUILD** job builds the matching grid definition files that AQUA and the LRA generator need to read and regrid the native model data:

- **Purpose**: create experiment-specific grid definitions for ocean and atmosphere components so that AQUA can work with the native simulation output before the LRA generation step.
- **Template**: ``templates/aqua/grid_build.sh``.
- **Platform**: runs on the default HPC partition (``<HPCARCH>``).
- **Container**: runs the AQUA CLI inside the AQUA Singularity image (``aqua-diagnostics_${AQUA.CONTAINER_VERSION}.sif``).
- **Run type**: this job runs once after the first simulation chunk has completed, and it is intended to run before the LRA generation workflow proceeds.
- **Dependencies**: this job depends on ``AQUA_SETUP``, ``SIM`` and ``DQC_BASIC`` for the first chunk; when enabled, the workflow also makes ``LRA_GENERATOR`` wait for it.
- **Key actions**:

  - Loads the platform configuration and the grid-building utilities.
  - Derives the ocean component name from the model name and builds the model-and-resolution identifier used by AQUA.
  - Validates the required grid configuration values, including ``AQUA.GRID_OCE``, ``AQUA.GRID_VERSION`` and the numeric resolution from ``CONFIGURATION.IFS.RESOL``.
  - Creates the output directory tree under ``AQUA_GRID_BUILD.GRID_OUTDIR`` (with component-specific subdirectories such as ``fesom`` or ``nemo``).
  - For the 2D ocean grid, it runs ``aqua set ${CATALOG_NAME}```, then ``aqua grids build`` with the catalog, model, experiment, source, grid name, component, original resolution, version and output directory. This step builds the mandatory ocean grid from ``AQUA_GRID_BUILD.SOURCE_OCE_2D``.
  - For the 3D ocean grid, it runs the same AQUA command again, this time adding ``--vert_coord ${VERT_COORD_3D}```, and uses the source configured in ``AQUA_GRID_BUILD.SOURCE_OCE_3D`` when that source is defined.
  - For the atmosphere/HEALPix grid, it runs ``aqua grids build`` with ``--yaml`` so that AQUA writes the registry entry directly, using the source configured in ``AQUA_GRID_BUILD.SOURCE_ATM``.
  - Adds ``--verify`` and ``--fix`` when those options are enabled in the workflow, and ``--rebuild`` when a forced rebuild is requested.
  - Reuses the existing grid files when the relevant flags are enabled (``AQUA_GRID_BUILD.CHECK_EXISTING_GRIDS`` and ``AQUA_GRID_BUILD.SKIP_IF_AVAILABLE``), and only rebuilds grids when requested or when the files are missing.
  - Updates the AQUA grid registry YAML files after the 2D ocean-grid, 3D ocean-grid and atmosphere-grid steps so that the generated grids are discoverable by later AQUA jobs.
  - Fails the job if a required grid cannot be created successfully.

.. _variable-mapping-aqua:
Variable mapping to AQUA commands
---------------------------------

This section lists the relevant variables that are used in the AQUA workflow. It also makes explicit which values are passed to the AQUA CLI commands or to the aqua-web wrapper used by the push step. This variables are defined in the following workflow configuration files (and can be overridden in the main Autosubmit configuration file of the experiment):

- ``conf/additional_jobs/aqua-True.yml``
- ``conf/additional_jobs/aqua_lra_generator-True.yml``
- ``conf/additional_jobs/aqua_grid_build-True.yml``
- ``conf/additional_jobs/sync_lra-True.yml``


Variables that are used in more than one step are listed under a dedicated **COMMON** section first:

COMMON
~~~~~~~~~~

- ``AQUA.CONTAINER_VERSION``: determines the Singularity image ``aqua-diagnostics_${CONTAINER_VERSION}.sif`` used by the AQUA jobs.
- ``PLATFORMS.<PLATFORM>.CATALOG_NAME``: it identifies the catalog tree used for the setup, analysis and publish steps.
- ``APP.OUTPATH``: it defines the analysis output path of the AQUA_ANALYSIS job and the source directory that is synced in the push job.
- ``MEMBER`` together with ``EXPERIMENT.MEMBERS``: these are converted into the realization value used in the analysis and push jobs.
- ``MODEL.RESOLUTION``: added to the model name for organization in the catalog e.g. if the model is "IFS-NEMO" and the resolution is "5km", the full model and directory name would be "IFS-NEMO-5km".
- ``AQUA.PREV_EXP`` and ``CONFIGURATION.ADDITIONAL_JOBS.LRA``: they are used to decide whether the analysis should target the current experiment or a previous experiment generated LRA data. Either ``AQUA.PREV_EXP`` must have a value or ``CONFIGURATION.ADDITIONAL_JOBS.LRA`` must be set to "True" (see :ref:`overview-aqua`)
- ``REQUEST.EXPVER``: it is used as the experiment version in setup and analysis (defines the environment variables EXPVER in the container calls), and as the branch identifier in the push job. When the analysis is run on a previous experiment, this variable is set to the value of ``AQUA.PREV_EXP`` (see :ref:`overview-aqua`).
- ``CONFIGURATION.ADDITIONAL_JOBS.AQUA_GRID_BUILD``: when it is True, the job ``AQUA_GRID_BUILD`` is executed after the first SIM chunk (see :ref:`overview-aqua`).

AQUA_SETUP
~~~~~~~~~~

- ``AQUA.INSTALL_DIR``: passed to ``aqua install ... -p "${AQUA_CONFIG}"`` and exported inside the container as ``AQUA_CONFIG``. Determines where AQUA is installed.
- ``PLATFORMS.<PLATFORM>.CATALOG_NAME``: it is used as the catalog name for ``aqua add "${CATALOG_NAME}" ...`` and later as the catalog target for the generated experiment entry.
- ``REQUEST.EXPVER``: it is used as environment variable ``EXPVER`` in the container call and as the name of the catalog file.
- ``AQUA.REGENERATE_CATALOGS``: it is a boolean flag that controls whether the setup job forces a fresh catalog generation. When it is set to ``True``, the setup job removes any existing experiment catalog file and runs ``aqua catgen`` again; when it is ``False`` or empty and the catalog file already exists, the job skips ``aqua catgen`` and leaves the existing entry in place. If the catalog file does not exist, ``aqua catgen`` is still run by default. It is set to ``True`` when the workflow run type is ``model``.
- ``CONFIGURATION.DATA_PORTFOLIO``: it is passed to ``aqua catgen -p "${DATA_PORTFOLIO}"`` as the data portfolio used to generate the catalog.
- ``AQUA.START_DATE``: it is injected into the config passed to ``aqua catgen -c $config`` with the key ``data_start_date``; if it is empty, the value falls back to the simulation start date.
- ``DEFAULT.EXPID``: it identifies the generated catalog configuration file used by ``aqua catgen``.
- ``REQUEST.MODEL_NAME_UPPER``, ``REQUEST.MODEL`` and ``MODEL.RESOLUTION``: they are used to build the model-and-resolution name that defines the catalog target path for the experiment.
- ``AQUA.GRID_OCE``, ``AQUA.GRID_ATM``, ``CONFIGURATION.DQC_PROFILE`` and ``MODEL.NAME``: these values are used to adjust the grids and matching-grid configuration before the catalog is generated.
- ``AQUA.FIXER_NAME``: name of the AQUA fixer configuration used to standardize the dataset (e.g. variable names, metadata, units, and coordinates). It is written into the generated catalog config as the ``fixer_name`` key consumed by ``aqua catgen``.

Additionally to the above, the following variables are used in the AQUA configuration template generated for this job ``config_catalog_${START_DATE}_AQUA_SETUP``:

.. literalinclude:: ../../../templates/aqua/config_catalog.yaml
   :language: yaml

You can find the original template in ``templates/aqua/config_catalog.yaml``. The workflow engine fills in the placeholders with the values from the configuration tree and writes the resulting file to the working directory. This file is passed to the AQUA CLI command ``aqua catgen -c $config ...`` to generate the catalog entry for the current experiment.

LRA_GENERATOR
~~~~~~~~~

- ``PLATFORMS.<PLATFORM>.CATALOG_NAME``: it is passed to ``aqua set ${CATALOG_NAME}``, selecting the catalog used by the LRA generation step.
- ``HPCROOTDIR``, ``DEFAULT.EXPID`` and ``JOBNAME``: they are combined to form the configuration file path ``ONLY_LRA_PATH`` used by ``aqua drop -c $ONLY_LRA_PATH ...``.
- ``MEMBER`` (autosubmit variable that takes the value of the current member) together with ``EXPERIMENT.MEMBERS``: these are converted into the realization value used in ``aqua drop ... --realization r$REALIZATION``.
- The variables ``CHUNK_START_YEAR``, ``CHUNK_START_MONTH`` and ``CHUNK_START_DAY`` autogenerated by Autosubmit are used to build the ``--startdate`` argument passed to ``aqua drop``. For additional details, please see `Autosubmit job variables documentation <https://autosubmit.readthedocs.io/en/master/userguide/variables.html#job-variables>`__.
- The variables ``CHUNK_SECOND_TO_LAST_YEAR``, ``CHUNK_SECOND_TO_LAST_MONTH`` and ``CHUNK_SECOND_TO_LAST_DAY`` autogenerated by Autosubmit are used to build the ``--enddate`` argument passed to ``aqua drop``.
- ``AQUA.INSTALL_DIR``: it is exported into the container as ``AQUA_CONFIG`` and used by the AQUA runtime environment.
- ``AQUA.DRIVER``: it is passed to ``aqua drop ... --driver $DRIVER`` to select the output format for the LRA generation. The default value is ``zarr``.

Additionally to the above, the following variables are used in the AQUA configuration template generated for this job ``only_lra_$JOBNAME``:

.. literalinclude:: ../../../templates/aqua/only_lra.yaml
   :language: yaml

You can find the original template file in ``templates/aqua/only_lra.yaml``. The workflow engine fills in the placeholders with the values from the configuration tree and writes the resulting file to the working directory.

The generated ``only_lra.yaml`` contains most DROP configuration: target resolution/frequency, output and temporary paths, model/experiment/source hierarchy, variables, worker counts, and realizations. These are read by the AQUA CLI when invoking ``aqua drop -c $ONLY_LRA_PATH ...``.

AQUA DROP uses:

- Direct CLI arguments: ``--driver``, ``--realization``, ``--startdate``, ``--enddate``, ``-d``.
- DROP YAML fields: ``AQUA.SOURCE_*``, ``AQUA.VARS_*``, ``AQUA.WORKERS_*``, ``AQUA.LOCAL_LRA_OUTPUT_PATH``, and the target resolution/frequency settings.
- ``AQUA.DRIVER`` appears both in the YAML and as a CLI argument; an explicit CLI value takes precedence.

AQUA_ANALYSIS
~~~~~~~~~~

- ``AQUA.EXPERIMENT_NAME``: it is passed to ``aqua analysis --exp $EXPERIMENT_NAME``.
- ``REQUEST.MODEL_NAME_UPPER`` and ``MODEL.RESOLUTION``: they are combined into the ``MODEL_AND_RES`` value and sent to ``aqua analysis --model $MODEL_AND_RES``.
- ``PLATFORMS.<PLATFORM>.CATALOG_NAME``: it is passed as the catalog name to ``aqua analysis --catalog $CATALOG``.
- ``AQUA.CATALOG_SOURCE``: it is passed to ``aqua analysis --source $CATALOG_SOURCE``.
- ``AQUA.ANALYSIS_CONFIG``: it is passed to ``aqua analysis --config $ANALYSIS_CONFIG``.
- ``MEMBER`` (autosubmit variable that takes the value of the current member) together with ``EXPERIMENT.MEMBERS``: these are converted into the realization value and forwarded as ``aqua analysis --realization r$REALIZATION``.
- ``APP.OUTPATH``: is passed as ``aqua analysis ...  --outputdir $OUTPATH``.
- ``AQUA.INSTALL_DIR``: it is exported into the container as ``AQUA_CONFIG``.
- ``AQUA.CARTOPY_DATA_DIR``: it is exported into the container environment for the analysis job.
- ``AQUA.SEARCH_TIME``: it is used by the post-check that verifies that recent PDF plots were written (``find ... -mmin -${SEARCH_TIME}``). Defaults to 15 minutes if not set in the configuration.
- ``AQUA.ANALYSIS_KIND``: it is passed to ``aqua analysis ... --kind $ANALYSIS_KIND`` to select the type of analysis to run. The allowed options are "default" (historical), "scenario" (projections) and "storyline" (story-nudging).

AQUA_PUSH
~~~~~~~~~~

- ``AQUA.BUCKET`` is passed to the ``/app/AQUA/cli/aqua-web/push_analysis.sh --bucket $BUCKET`` used to push AQUA analysis figures. It is defined per run type in ``conf/run_types/<RUN.TYPE>.yml``: ``aqua-web-operational`` for ``operational`` and ``aqua-web`` for every other run type.
- ``AQUA.REPOSITORY``: is passed to the ``/app/AQUA/cli/aqua-web/push_analysis.sh --repository $REPOSITORY`` used to push AQUA analysis figures. It is defined per run type in ``conf/run_types/<RUN.TYPE>.yml``: ``DestinE-Climate-DT/aqua-web-operations`` for ``operational`` and ``DestinE-Climate-DT/aqua-web`` for every other run type.
- ``AQUA.AWS_PROFILE``: it is defined as an environment variable in the container before running ``/app/AQUA/cli/aqua-web/push_analysis.sh``.
- ``APP.OUTPATH``: it defines the local source directory (``indir``)  containing the output used in ``aqua-web/push_analysis.sh ... $indir [exps]``.
- ``PLATFORMS.<PLATFORM>.CATALOG_NAME``, ``REQUEST.MODEL_NAME_UPPER``, ``MODEL.RESOLUTION``, ``AQUA.EXPERIMENT_NAME`` and the resolved realization: these values are combined into the ``exps`` path that is passed to the ``aqua-web/push_analysis.sh ... [indir] $exps``.
- ``AQUA.EXPERIMENT_NAME``: it is also used for the public catalog branch label and for the experiment path that is published.
- ``REQUEST.EXPVER``: it is used in the branch name for the catalog update.
- ``MEMBER`` together with ``EXPERIMENT.MEMBERS``: these are converted into the realization value and included in the published path.
- ``AQUA.PREV_EXP`` and ``CONFIGURATION.ADDITIONAL_JOBS.LRA``: they control the branch naming and whether catalog publication should be attempted. Only if ``CONFIGURATION.ADDITIONAL_JOBS.LRA`` is ``True`` the catalog update is attempted.
- ``AQUA_PUSH.PUSH_FIGURES`` and ``AQUA_PUSH.PUSH_CATALOG``: they gate whether figures and catalog updates are published. ``PUSH_CATALOG`` is set to ``True`` by default. ``PUSH_FIGURES`` is set to ``True`` by default unless SYNC_LRA is enabled, in which case it is set to ``False``.
- ``AQUA.GROUPING_CONFIG``: it is passed to ``aqua-web/push_analysis.sh --config ${GROUPING_CONFIG}`` to control the grouping of figures published to the AQUA dashboard.

SYNC_LRA
~~~~~~~~~~

- ``AQUA.LOCAL_LRA_OUTPUT_PATH``: it defines the source directory root for the LRA files that are copied from the HPC to the central LUMI location.
- ``AQUA.CENTRAL_LRA_OUTPUT_PATH``: it defines the target directory root on LUMI where the synchronized LRA files are stored.
- ``PLATFORMS.<PLATFORM>.CATALOG_NAME``: it is used as the catalog name in the generated source and target LRA paths.
- ``REQUEST.MODEL_NAME_UPPER`` and ``MODEL.RESOLUTION``: they are combined into the model-and-resolution directory name used in the rsync path.
- ``AQUA.EXPERIMENT_NAME``: it is used as the experiment directory name in the synchronized LRA path.

UPDATE_CATALOG
~~~~~~~~~~

- ``HPCROOTDIR``: it is used to locate the source catalog file under the HPC catalog tree.
- ``AQUA.LOCAL_LRA_OUTPUT_PATH``: it is the literal string replaced in the catalog YAML so that the LRA path points to the shared LUMI location.
- ``AQUA.CENTRAL_LRA_OUTPUT_PATH``: it is the replacement string inserted into the catalog file during the path update.
- ``PLATFORMS.<PLATFORM>.CATALOG_NAME``: it identifies the catalog tree containing the experiment entry to update.
- ``REQUEST.MODEL_NAME_UPPER`` and ``MODEL.RESOLUTION``: they are combined into the model-and-resolution directory name used to locate the catalog file.
- ``AQUA.EXPERIMENT_NAME``: it is used to select the experiment-specific catalog YAML file.

PUSH_UPDATED_CATALOG
~~~~~~~~~~

No dedicated variable mapping is needed beyond the one already documented for ``AQUA_PUSH``: this job calls the same ``aqua_push.sh`` logic with the same input variables, but with ``PUSH_FIGURES=false`` and ``PUSH_CATALOG=true`` so that only the catalog publication path is exercised.

AQUA_GRID_BUILD
~~~~~~~~~~

- ``AQUA_GRID_BUILD.CHECK_EXISTING_GRIDS`` and ``AQUA_GRID_BUILD.SKIP_IF_AVAILABLE``: when both values are ``True``, the script checks whether a matching 2D or 3D grid file already exists before calling ``aqua grids build`` and skips the build if a suitable file is already present.
- ``AQUA_GRID_BUILD.REBUILD``: when set to ``True``, the workflow forces the build even if the corresponding file already exists, and the value is passed to ``aqua grids build`` as ``--rebuild``.
- ``AQUA_GRID_BUILD.VERIFY_GRIDS``: passed to ``aqua grids build`` as ``--verify`` for the ocean and atmosphere grid builds.
- ``AQUA_GRID_BUILD.FIX_COORDINATES``: passed to ``aqua grids build`` as ``--fix`` for the ocean and atmosphere grid builds.
- ``AQUA_GRID_BUILD.LOGLEVEL``: passed to the ``aqua grids build .. --loglevel $LOGLEVEL``.
- ``AQUA_GRID_BUILD.SOURCE_OCE_2D``: used as the source for the mandatory 2D ocean grid build and passed to the CLI as ``aqua grids build ... -s ${SOURCE_OCE_2D}``, so the job builds the grid from the configured native ocean source.
- ``AQUA_GRID_BUILD.SOURCE_OCE_3D`` and ``AQUA_GRID_BUILD.VERT_COORD_3D``: used as the source for the optional 3D ocean grid build and passed to the CLI as ``aqua grids build ... -s ${SOURCE_OCE_3D} --vert_coord ${VERT_COORD_3D}``.
- ``AQUA_GRID_BUILD.SOURCE_ATM``: used as the source for the atmosphere/HEALPix grid build and passed to the CLI as ``aqua grids build ... -s ${SOURCE_ATM}``. For this case the wrapper also adds ``--yaml`` so that AQUA writes the registry entry directly instead of creating a physical grid file.
- ``AQUA_GRID_BUILD.GRID_OUTDIR``: Used to create the output directories and passed to the AQUA CLI as ``aqua grids build ... --outdir ${GRID_OUTDIR}/$component`` and used as the root directory for the generated grids. The script creates component-specific subdirectories under it (for example ``FESOM``, ``NEMO``, ``IFS`` and ``HealPix``) and stores the built files there.
- ``AQUA.GRID_OCE``: used as the ocean grid name (``ORIGINAL_RESOLUTION``) and passed to the CLI as ``aqua grids build ... --original ${ORIGINAL_RESOLUTION}``, so AQUA knows which native ocean grid definition to build.
- ``AQUA.GRID_VERSION`` (through ``AQUA_GRID_BUILD.GRID_VERSION``): passed to the CLI as ``aqua grids build ... --version ${GRID_VERSION}``, and also used in the generated file names and registry entry names.
- ``AQUA.GRID_ATM``: used as the native atmosphere resolution for the HEALPix build and passed to the CLI as ``aqua grids build ... --original ${ATM_NATIVE_RES}``.
- ``AQUA.RESOLUTION_ATM``: used by the script to decide whether an atmosphere grid file already exists before attempting a rebuild.
- ``AQUA.RESOLUTION_OCE``: used when the script updates the YAML registry so that the generated ocean grid entries point to the correct registry path names.
- ``REQUEST.MODEL_NAME_UPPER`` and ``MODEL.RESOLUTION``: combined and passed to the AQUA CLI as ``aqua grids build ... -m ${REQUEST.MODEL_NAME_UPPER}-${MODEL.RESOLUTION}``, allowing the catalog lookup to resolve the correct model/experiment/source triplet.
- ``REQUEST.EXPVER``: passed to the AQUA CLI as ``aqua grids build ... -e ${EXPVER}``, identifying the experiment version used by the grid build.
- ``PLATFORMS.<PLATFORM>.CATALOG_NAME``: passed to the CLI as ``aqua grids build ... --catalog ${CATALOG_NAME}``; before the build the wrapper also runs ``aqua set ${CATALOG_NAME}`` so that the selected catalog is active for the build.
- ``MODEL.NAME``: used to derive the ocean-component name from the model string (for example ``ifs-fesom`` becomes ``FESOM``), and this derived value is passed to the CLI as ``aqua grids build ... --modelname ${OCE_COMPONENT}`` for the ocean builds. The lower-cased form is also used as the ``--gridname`` argument for the same build calls.
