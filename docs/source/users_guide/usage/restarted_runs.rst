Restarted runs
--------------

It's common to want to restart a model run from a previous experiment. This is possible in the workflow, but requires some configuration.

To restart a run from a previous experiment, you need to set the following parameters in your `main.yml` configuration file:

- `RUN.RESTARTED_RUN`: This should be set to `true` to indicate that you want to restart a run.

- `RUN.RESTART_FROM`: This should be set to the experiment ID (EXP_ID) of the run you want to restart from. This tells the workflow where to look for the restart files.

- `CONFIGURATION.IFS.START_DATE`: This should be set to the start date of the run you want to restart from, in the format `YYYYMMDD`. This is used to pass the correct information to IFS.

- (optional) `MODEL.RESTARTS_FROM_PATH`: This can be set to the specific path where the restart files are located. If not set, the workflow will assume a default path based on the `RUN.RESTART_FROM` and your user and project directories.

When you set these parameters, the workflow will copy the necessary restart files from the specified experiment to a new directory for the current run. The model will then use these files to restart from the specified point.

For IFS-FESOM, the default path is the source member's restart at the simulation start date (``restarts/<IFS.START_DATE>/<MEMBER>/<SDATE>_000000Z/``). If the source ran with a bundle older than ``DE_CY48R1.0_climateDT_20260910``, set ``MODEL.RESTARTS_FROM_PATH`` to its ``current/`` directory instead.

An IFS-FESOM experiment started with an older bundle can also continue in place, without a restarted run. After its last completed chunk N, the restart for chunk N+1 is in ``restarts/<SDATE>/<MEMBER>/<N+1>/`` (NRT: ``<N+1>/1/``). Rename it to the start date of chunk N+1, copy ``fesom.clock`` to its top and remove the ``current`` link:

.. code-block:: bash

   cd <HPCROOTDIR>/restarts/<SDATE>/<MEMBER>
   mv <N+1> <YYYYMMDD>_000000Z
   cp <YYYYMMDD>_000000Z/fesom_raw_restart/fesom.clock <YYYYMMDD>_000000Z/
   rm current

Then set ``MODEL.VERSION`` to ``DE_CY48R1.0_climateDT_20260910``, refresh the experiment with this workflow version and run chunk N+1.

.. warning::
   Both routes above continue a run with a newer bundle than the one it started with. A newer bundle can change the model source, namelists or input data, so the continued chunks may not be scientifically consistent with the earlier ones. Check the bundle's release notes first. To keep a run consistent, finish it with the bundle and the workflow version (6.2.x) it started with.
