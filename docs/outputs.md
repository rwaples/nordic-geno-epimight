# Outputs, the folder to share, and findings

This page describes what a run writes to its output folder (`out/` below), what may leave
your server, and what to do when a run stops. Terms in bold are in the
[glossary](glossary.md).

## What each step writes

`pixi run study` (or `apptainer run IMAGE study`) runs the six steps in order. Each step
writes its own folder and a `DONE` file when it finishes. A step won't start until the step
before it is done, and rerunning a step deletes the output of every later step.

| Step | Folder | What to look at |
|---|---|---|
| `check` | `out/1_check/` | `findings.tsv`: every problem with your inputs (below). `pedigree_coverage.tsv`: pedigree people with no trait row, per birth decade. `trait_population.tsv`: per trait file, its people, cases, competing events, censored and how many of the study population it lacks. `rg_population.tsv`: per rg pair, the people in each trait's file, in both, and only in the relatives trait's file. These three are written only when the check passes. `pedsum/`: pedsum's logs. `run.yaml`: what the check read |
| `cohort` | `out/2_cohort/` | `cohort.tsv`: the **cohort table**, EPIMIGHT's input. `relatives_n.tsv`: one row per proband and trait, with the proband's outcome, strata and `relatives_n_<relationship>` for all eight relationships (relatives with a row in the trait's file, inside the relatives' window), from which the CIFs with and without relatives are drawn. `rules.tsv`: how many people each trait rule dropped or censored. `relatives_coverage.tsv`: per trait, relationship (all eight) and the relative's birth decade, the pairs whose relative has no row in the trait's file and so never counts for it. `half_sib_pairs.tsv`: per half-sib relationship (HS, mHS, pHS), the pairs kept and dropped by the plan's `half_sibs_need_both_parents` (none dropped when it is off) |
| `epimight` | `out/3_epimight/` | `jobs.tsv`: each EPIMIGHT call's outcome, warnings and seconds, the analyses' calls first, then one `cif_relatives` call per trait and relationship |
| `tables` | `out/` | `h2.tsv`, `rg.tsv`, `cif.tsv`, `cohort_summary.tsv`, `run.yaml` (below); `4_tables/tables.rds` has the unrounded values |
| `report` | `out/report.html` | One page with every result and plot, including each trait's CIFs with and without relatives against its population curve and their ratio |
| `export` | `out/6_export/` | The only folder you send (below) |

Everything in `out/` except `6_export/` holds individual-level data or unsuppressed counts
and stays on your server.

## Result tables

Numbers are rounded to 6 significant digits.

| File | One row per | Contents |
|---|---|---|
| `h2.tsv` | analysis and **stratum**, plus a pooled row per analysis | h² with its sandwich SE and 95% interval, EPIMIGHT's own SE (`se_native`), the age the estimate is for, and a note |
| `rg.tsv` | the same | rg with the same columns, plus `rhh` with its sandwich SE and 95% interval (`rhh_se_sandwich`, `rhh_l95_sandwich`, `rhh_u95_sandwich`) and EPIMIGHT's own SE (`rhh_se_native`), and the two h² values it uses |
| `cif.tsv` | analysis, curve, stratum and age | The cumulative incidence (**CIF**) curves each analysis uses, then each trait's CIFs with and without relatives, with `cases`, the cumulative number of cases up to that age |
| `cohort_summary.tsv` | trait, relationship and stratum | Probands, cases, competing events, censored, probands with relatives and with affected relatives, relatives and affected relatives |
| `run.yaml` | | How the run was made (below) |

Reading the estimate tables:

- `level` is `stratum` for one stratum and `pooled` for the fixed-effect pool of the strata.
  `n_strata` counts the strata that entered; a note says when some did not.
- `age_min` and `age_max`: the ages a stratum's estimate reads. For h² there is one: the
  oldest age that the population and family-history CIF curves share, the end of the h²
  table. When EPIMIGHT's h² there is not above 1e-10 (or its SE is not finite), the
  stratum has no h², with a note, and stays out of the pool and of rg: an earlier age is
  not read. Each CIF curve runs to the end of its follow-up. rg reads each input at its
  own age: the index trait's population and cross curves at the last age they share, the
  relatives trait's population curve at its last age, and each h² at the end of its h²
  table. `age_min` and `age_max` span those four ages. The pooled row gives the range
  over its strata.
- Report the sandwich interval (`l95_sandwich`, `u95_sandwich`). `se_native` treats every
  relative pair as independent and is there only for comparison.
- Intervals are not cut to [0, 1]: an h² interval can go below 0 or above 1 in a small
  stratum.
- When EPIMIGHT can't estimate a stratum or an analysis, the row stays, with NA values and
  a note giving the reason. In the oldest birth cohorts this is common: their parents
  often have no trait rows, so they have no affected parent to count.
- `rhh`, the liability-scale genetic covariance, is EPIMIGHT's; in a stratum it equals
  `rg × sqrt(h2_index_at_age × h2_relatives_at_age)`, each h² at the age rg read it. A
  pooled row's `rhh` is EPIMIGHT's own pool of the strata's rhh, each weighted by its own
  SE, not rg's weights, so it is not the pooled `rg` times a pooled h²; its two h² columns
  are NA. Report rhh's sandwich interval (`rhh_l95_sandwich`, `rhh_u95_sandwich`), as for
  rg: it counts the relative pairs' dependence, which `rhh_se_native` treats as
  independent. rhh is computed from three CIFs (the index trait's population curve, the
  cross curve and the relatives trait's population curve), not from the h² values, so its
  sandwich SE carries the uncertainty of those three curves only. A row with an rhh but
  no rhh sandwich SE (its variance came out negative) has the note "rhh sandwich SE
  unavailable; no rhh interval".
- In `cif.tsv`, `cohort` is `population` (everyone with the trait's rows),
  `family_history` (probands with an affected relative of the relationship, for h²) or
  `cross` (probands whose relative has the other trait, for rg). Each curve starts with a
  row at age 0, where its CIF is 0, and ends at its probands' last follow-up age, as
  `cmprsk::cuminc` lays out a curve.
- After the analyses' curves, `cif.tsv` has two more for every trait and each of the eight
  relationships: `with_relatives` (probands with at least one relative of the relationship
  who has a row in the trait's file, inside the relatives' window) and `without_relatives`
  (the other probands). They are the population curve's estimator over those two groups,
  in the same strata, so their last rows' `cases` add up to the population curve's.
  `relationship` names the relationship, `index_trait` and `relatives_trait` are both the
  trait, and `analysis_id` is NA: they belong to no analysis. For each trait, the report
  shows a grid of the ratio of the two at the last age both curves have a row, one row per
  relationship and one column per stratum, then each relationship's curves against the
  population curve, one panel per stratum. A grid holds 16 strata at most and a plot 24;
  more strata take more of them, split evenly.

### run.yaml

`out/run.yaml` records the site, the plan's checksum (two sites ran the same plan when
these match), the kit's version and commit, the EPIMIGHT and pedigreegraph versions, a
checksum of every input file, the settings (including `half_sibs_need_both_parents`), the
analyses, the study-population size, the half-sib pairs kept and dropped per relationship
(`half_sib_pairs`, from `2_cohort/half_sib_pairs.tsv`), warnings, EPIMIGHT call counts and
run time (`epimight: wall_seconds`), and the row count of each output.

A kit `version` ending in `-dirty` means the kit was built from changed files: in a
checkout, files under `kit/` had uncommitted changes when `pixi run setup` ran; in an
image, anything in the repository it was built from. A collaborator's run should not show
it. In a checkout, run `git status`, undo the change and rerun `pixi run setup`; for an
image, ask for a clean one.

## The folder to share

`out/6_export/` holds `h2.tsv`, `rg.tsv`, `cif.tsv`, `cohort_summary.tsv`, `run.yaml` and a
`report.html` built from them, with these changes:

- Every count from 1 to `export_min_count` (5 in the shared plan) is suppressed. In
  `cohort_summary.tsv` such cells are NA, and when one of cases, competing and censored is
  suppressed the other two are too, since they add up to the probands.
- CIF rows whose cumulative cases are 1 to `export_min_count` are left out.
- A trait's `with_relatives` and `without_relatives` curves share out its population
  curve's cases, so one curve's small count would be the population's less the other's. In
  each relationship and stratum, both curves lose every row before the first age at which
  both have more than `export_min_count` cases, and all their rows when one of them ends
  with 1 to `export_min_count`. A curve with no case leaves the other equal to the
  population curve, so that one is shown as it is.
- `run.yaml` names the input files without their paths and records what was suppressed.

These rules are preliminary. Nothing yet covers small differences between neighbouring
cells, such as one new case between two ages of a CIF curve. One such difference comes
from the rule above: just before a pair of curves is first shown, one of them had
`export_min_count` cases or fewer, and with the population curve that can give its count
exactly (in the toy's export, a count of 5 in 10 of its 72 pairs).
Before sending:

1. Open `6_export/report.html` and `6_export/cohort_summary.tsv` and look for anything
   your register's disclosure rules don't allow.
2. Follow your server's export review.
3. Zip the folder (`zip -r <site>-export.zip out/6_export`) and send it to
   **TODO: recipient and channel**.

## When a run stops

### The check step

The check step reads every input and lists each problem in `out/1_check/findings.tsv`
before stopping, so one run shows them all. Each row has:

| Column | Meaning |
|---|---|
| `code` | A fixed name for the problem, such as `date_after_study_end` |
| `severity` | `STOP` stops the run; `WARN` doesn't |
| `file` | The file it is in |
| `count` | How many rows or values are affected |
| `message` | What is wrong |
| `examples` | Up to ten examples, such as ids |

The check step stops on any input it can't use: unknown keys in the site file, unknown
columns in the plan's tables, missing files, a path the image can't have
(`path_not_in_image`: a Windows path, or `~` under Docker), bad dates or statuses, a code on someone who
isn't a case, duplicate ids, ids missing from the pedigree, a missing stratum value, anything pedsum finds in the pedigree, or installed
software that differs from the kit's pinned versions. The formats it checks are in
[step-0.md](step-0.md).

These warnings don't stop the run:

- `few_cases`: a trait has fewer than 10 cases in some stratum. Its estimates there will be
  imprecise or missing.
- `trait2_unused`: a trait sets `trait2` but its `exclude_trait2` is `none`, so the
  second trait does nothing.
- `trait_population_differs`: the trait files don't all list the same people.
  `trait_population.tsv` has the counts per file.
- `rg_population_differs`: an rg pair's relatives trait's file lists people the index
  trait's file doesn't. Until EPIMIGHT is fixed
  ([rwaples/epimight#13](https://github.com/rwaples/epimight/issues/13)), its cross CIF
  counts them with no status, so that rg is biased, and the cross curve's `probands` and
  `cases` in `cif.tsv`, which count only the index trait's people, differ from the curve
  EPIMIGHT drew.
- `trait2_rows_missing`: a trait's `exclude_trait2` rule can't see the second trait's
  onsets of people missing from the second trait's file, so it keeps them.

`run.yaml` counts the warnings, without examples.

### Later steps

- A step started before the step before it finished, or an input file's content or the kit
  changed since `check`. The message names the command to run. The same file in another
  folder is not a change.
- The cohort step stops (`trait_no_probands` in `2_cohort/findings.tsv`) when a trait's
  rules leave nobody.
- The tables step stops (`4_tables/findings.tsv`) when EPIMIGHT's outcome differs from
  what the kit predicted: an error the kit didn't predict, a call that ran when the kit
  expected EPIMIGHT to stop, or rg ages the kit can't rebuild. Please report these, with
  the findings file and `3_epimight/jobs.tsv`.
