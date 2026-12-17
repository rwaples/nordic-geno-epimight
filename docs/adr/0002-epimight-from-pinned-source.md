# EPIMIGHT is built from a pinned commit of its sandwich branch

Status: accepted (2026-10-14). ADR 0006 adds an Apptainer image built from this install.

Amended 2026-11-17: "Step 0" below is `pixi run setup`. The kit now calls it setup and
uses step 0 for the site's data preparation (`docs/step-0.md`). Setup also installs the
kit's own package, `nordicepimight`.

Amended 2026-11-20: the pin moved from BioPsyk/epimight's `sandwich` branch to the fork
branch `rwaples/epimight@epimight-wcinc` (`bb8263d`), which descends from the old pin
`55803e1`. It computes every CIF with one weighted cumulative incidence (cmprsk's
estimator and variance, also for the weighted curves), reads h² and rg at the end of
follow-up, drops h² at or below 1e-10, and stops `run_cif` on a curve with no case. The
kit's self-test reference comes from the Python port that matches this branch. The pin
returns to a BioPsyk commit once BioPsyk merges these changes.

Amended 2026-11-22: the pin moved to the fork's `master` (`779c568`), which merges
`epimight-wcinc` and adds no change to the estimates. It adds documentation and a stop on a
meta-analyzed CIF with no row to pool, which the kit never runs (it meta-analyzes only rg).

Amended 2026-12-07: the pin moved to the fork's `master` (`f0d23aa`), which changes the
estimates. A cross cohort keeps only the index trait's probands (rwaples/epimight#13), and
stops when none of them has a row for the relatives trait. Every h² (the stratum headline,
the pool, and the h² rg reads) is read at the end of its h² table, the last age the
population and family-history CIFs share; a stratum whose h² there was dropped has no h²
and no rg, where the old pin stepped back to an earlier age (rwaples/epimight#17). The
pooled rg also carries rhh, pooled on rhh's own SEs. The kit's predicted stops, its rg age
rebuild and the self-test reference (fitACE_epimight's `"table_end"` rule) follow it.

Amended 2026-12-17: the pin moved to the fork's `master` (`efee10e`), which changes no
estimate. A stratified CIF stops when a parallel worker is killed or fails, where it left
that worker's strata out of its result (`ccd50bf`). `Pipeline$new` and the first cohort a
pipeline reads take less memory (`cc35bfa`, `efee10e`), so the `epimight` step fits 8
million people in 64 GB with `epimight_runs: 2`.

## Context

The first version ran EPIMIGHT in BioPsyk's Docker image, pinned by digest. That image
predates `run_h2_pooled`, so pooled h² came out empty. BioPsyk republishes the
`2.2.0-sandwich` tag whenever the branch is published, so the tag alone does not say what
ran. Register servers often have no Docker.

## Decision

Step 0 of the kit downloads and builds the software it needs. It builds EPIMIGHT from one
pinned commit of the `sandwich` branch of BioPsyk/epimight, and the pedigreegraph R
package from one pinned pedigree-graph tag. The Docker and Apptainer runtimes are
dropped.

## Consequences

- The first install needs internet access and a Rust toolchain, because pedigreegraph
  compiles Rust.
- Moving to a newer EPIMIGHT means changing the pin and rerunning the self-test.
- pixi provides R, Rust and EPIMIGHT's CRAN dependencies from conda-forge, locked in
  `pixi.lock` next to pedsum. Step 0 (`pixi run setup`) adds only the two GitHub packages
  to that environment. Collaborators install pixi and nothing else.
- Each run records the installed EPIMIGHT commit and pedigreegraph version.
